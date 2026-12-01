#!/usr/bin/env bash
# Lesson 18.04 lab: troubleshooting networking, following the docs' "Debug Services" flow. A Service
# with a wrong selector, a wrong targetPort, pods that aren't ready, a DNS name from the wrong
# namespace, a DNS outage, a NetworkPolicy that blocks traffic, and a check of kube-proxy's rules.
# Creates the kind cluster "netdebug" (1 control plane + 1 worker). No ports published.
# Needs: docker, kind, kubectl, jq on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
# fetch URL from a client pod; print "ok", or the kind of failure
fetch() { local ns=$1 url=$2 out; out=$(k -n "$ns" exec client -- sh -c "wget -T 3 -q -O- '$url' 2>&1 | head -c 400; echo rc=\$?" 2>&1 || true)
  if echo "$out" | grep -q 'Welcome to nginx'; then echo ok
  elif echo "$out" | grep -qi 'bad address'; then echo 'bad address (DNS)'
  elif echo "$out" | grep -qi 'refused'; then echo 'connection refused'
  elif echo "$out" | grep -qi 'timed out'; then echo 'timed out'
  else echo "other: $(echo "$out" | tr '\n' ' ' | head -c 80)"; fi; }
eps_ready() { k get endpointslice -l kubernetes.io/service-name=web -o json | jq '[.items[].endpoints[]? | select(.conditions.ready==true)] | length'; }
eps_total() { k get endpointslice -l kubernetes.io/service-name=web -o json | jq '[.items[].endpoints[]?] | length'; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name netdebug --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name netdebug >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name netdebug >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
for _ in $(seq 30); do k get sa default >/dev/null 2>&1 && break; sleep 1; done
k apply -f "$K8S/app.yaml" >/dev/null
k rollout status deploy/web --timeout=120s >/dev/null; k wait --for=condition=Ready pod/client --timeout=120s >/dev/null; k -n other wait --for=condition=Ready pod/client --timeout=120s >/dev/null

step "1. A selector that matches nothing"
k apply -f "$K8S/svc-bad-selector.yaml" >/dev/null; sleep 3
rec sel_fetch "$(fetch default http://web)"
rec sel_endpoints "$(eps_total)"
rec sel_selector "$(k get svc web -o jsonpath='{.spec.selector.app}') vs pod label $(k get pods -l app=web -o jsonpath='{.items[0].metadata.labels.app}')"
rec sel_dns_ok "$(k exec client -- nslookup web.default.svc.cluster.local 2>&1 | grep -c '^Address' | awk '{print ($1>=1)?"resolves":"no"}')"

step "2. A wrong targetPort"
k apply -f "$K8S/svc-bad-port.yaml" >/dev/null; sleep 3
rec port_fetch "$(fetch default http://web)"
rec port_endpoints "$(eps_ready) ready, port $(k get endpointslice -l kubernetes.io/service-name=web -o jsonpath='{.items[0].ports[0].port}')"
P=$(k get pods -l app=web -o jsonpath='{.items[0].status.podIP}')
rec pod_ip_direct "$(fetch default http://$P:80)"
k apply -f "$K8S/svc-good.yaml" >/dev/null; sleep 3
rec fixed_fetch "$(fetch default http://web)"

step "3. Pods that aren't ready"
for p in $(k get pods -l app=web -o name); do k exec "$p" -- rm /usr/share/nginx/html/index.html; done
for _ in $(seq 30); do [ "$(eps_ready)" = 0 ] && break; sleep 1; done
rec unready_endpoints "$(eps_ready) ready of $(eps_total)"
rec unready_fetch "$(fetch default http://web)"
rec unready_pods_running "$(k get pods -l app=web --field-selector=status.phase=Running --no-headers | wc -l)"
for p in $(k get pods -l app=web -o name); do k exec "$p" -- sh -c 'echo "<h1>Welcome to nginx</h1>" > /usr/share/nginx/html/index.html'; done
for _ in $(seq 30); do [ "$(eps_ready)" = 2 ] && break; sleep 1; done
rec ready_again "$(eps_ready) ready; $(fetch default http://web)"

step "4. DNS: the wrong namespace"
rec other_short_name "$(fetch other http://web)"
rec other_ns_name "$(fetch other http://web.default)"
rec other_fqdn "$(fetch other http://web.default.svc.cluster.local)"
rec other_search "$(k -n other exec client -- cat /etc/resolv.conf | grep '^search' | awk '{print $2}')"

step "5. DNS outage"
CIP=$(k get svc web -o jsonpath='{.spec.clusterIP}')
k -n kube-system scale deploy coredns --replicas=0 >/dev/null
for _ in $(seq 60); do [ "$(k -n kube-system get pods -l k8s-app=kube-dns --no-headers 2>/dev/null | wc -l)" = 0 ] && break; sleep 1; done
rec outage_name "$(fetch default http://web)"
rec outage_ip "$(fetch default http://$CIP)"
k -n kube-system scale deploy coredns --replicas=2 >/dev/null; k -n kube-system rollout status deploy/coredns --timeout=120s >/dev/null; sleep 3
rec dns_back "$(fetch default http://web)"

step "6. A NetworkPolicy blocks traffic"
k apply -f "$K8S/deny-ingress.yaml" >/dev/null; sleep 5
rec deny_fetch "$(fetch default http://web)"
rec deny_endpoints "$(eps_ready) ready"
rec policies "$(k get networkpolicy -o name | sed 's#.*/##' | paste -sd,)"
k apply -f "$K8S/allow-client.yaml" >/dev/null; sleep 5
rec allow_fetch "$(fetch default http://web)"
rec allow_other_ns "$(fetch other http://web.default)"
k delete -f "$K8S/deny-ingress.yaml" -f "$K8S/allow-client.yaml" >/dev/null; sleep 5
rec policies_removed "$(fetch other http://web.default)"

step "7. Is kube-proxy proxying?"
rec kube_proxy_pods "$(k -n kube-system get pods -l k8s-app=kube-proxy --field-selector=status.phase=Running --no-headers | wc -l)"
rec kube_proxy_mode "$(k -n kube-system get cm kube-proxy -o jsonpath='{.data.config\.conf}' | awk '/^mode:/ {print $2}' | tr -d '"' | sed 's/^$/(default)/')"
rec svc_rules "$(dk exec netdebug-worker sh -c "iptables-save 2>/dev/null | grep -c 'default/web' ; nft list ruleset 2>/dev/null | grep -c 'default/web'" | awk '{s+=$1} END {print (s>0)?"rules for default/web present":"none"}')"

echo; echo "results in $OUT"
