#!/usr/bin/env bash
# Lesson 12.06 lab: egress, source NAT and an egress gateway pattern. What source address an outside
# server sees from pods on different nodes, routing apps through one proxy pinned to a node (one
# fixed source address), locking apps to that path with NetworkPolicy, and what happens to the
# source address when the gateway moves.
# Creates the kind cluster "egw1" (1 control plane + 2 workers) and one helper nginx container,
# "egw1-ext", on the kind Docker network, playing a partner's server outside the cluster. No ports
# are published.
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
# seen POD -> the client address the outside server saw for a direct request (or blocked/failed)
seen() { local out; out=$(k -n "${1%%/*}" exec "${1##*/}" -- sh -c "timeout 15 wget -T 3 -q -O- '$2' 2>&1" 2>&1 || true)
  if echo "$out" | grep -q '^client='; then echo "$out" | sed -n 's/^client=//p' | head -1
  elif echo "$out" | grep -qi 'timed out'; then echo blocked; else echo "failed"; fi; }
who() { case $1 in "$W1") echo egw1-worker;; "$W2") echo egw1-worker2;; "$CPIP") echo egw1-control-plane;; blocked|failed) echo "$1";; 10.244.*) echo "pod-ip";; *) echo "other:$1";; esac; }
nodeip() { dk inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$1"; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name egw1 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name egw1 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 3 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 3 ] || { echo "only $(k get nodes --no-headers | wc -l) of 3 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name egw1 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
# "A partner's server": nginx on the kind Docker network that answers with the client address it sees.
dk run -d --name egw1-ext --label techtohire.lab=12.06 --network kind nginx:alpine sh -c "printf 'server { listen 80; location / { default_type text/plain; return 200 \"client=\$remote_addr\\\\n\"; } }\\n' > /etc/nginx/conf.d/default.conf && exec nginx -g 'daemon off;'" >/dev/null
EXT=$(nodeip egw1-ext); W1=$(nodeip egw1-worker); W2=$(nodeip egw1-worker2); CPIP=$(nodeip egw1-control-plane)
for _ in $(seq 20); do curl -s -m 2 "http://$EXT/" | grep -q '^client=' && break; sleep 1; done
sed "s/EXT_IP/$EXT/" "$K8S/app.yaml" | k apply -f - >/dev/null
for ns in apps egress; do for _ in $(seq 30); do k -n $ns get sa default >/dev/null 2>&1 && break; sleep 1; done; done
sed "s/EXT_IP/$EXT/" "$K8S/app.yaml" | k apply -f - >/dev/null
k -n apps wait --for=condition=Ready pod/client-1 pod/client-2 --timeout=120s >/dev/null
k -n egress rollout status deploy/proxy --timeout=120s >/dev/null
P1=$(k -n apps get pod client-1 -o jsonpath='{.status.podIP}')

step "0. The outside server"
rec ext_outside_cluster "$(case $EXT in 10.244.*) echo no;; *) echo yes;; esac)"
rec ext_sees_this_host "$(curl -s -m 3 "http://$EXT/" | sed -n 's/^client=//p' | grep -q . && echo yes || echo no)"

step "1. Direct egress: who does the partner see?"
rec direct_client_1 "$(who "$(seen apps/client-1 http://$EXT/)")"
rec direct_client_2 "$(who "$(seen apps/client-2 http://$EXT/)")"
rec pod_ip_hidden "$( [ "$(seen apps/client-1 http://$EXT/)" != "$P1" ] && echo yes || echo no)"
rec masquerade_rule "$(dk exec egw1-worker sh -c 'iptables-save -t nat 2>/dev/null; nft list ruleset 2>/dev/null' | grep -c -i 'masquerade' | awk '{print ($1>0)?"present":"absent"}')"

step "2. Through one gateway"
rec via_proxy_client_1 "$(who "$(seen apps/client-1 http://proxy.egress:8080/)")"
rec via_proxy_client_2 "$(who "$(seen apps/client-2 http://proxy.egress:8080/)")"

step "3. Making the gateway the only way out"
k apply -f "$K8S/policies.yaml" >/dev/null
cat <<EOF2 | k apply -f - >/dev/null
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: proxy-egress, namespace: egress}
spec:
  podSelector: {matchLabels: {app: proxy}}
  policyTypes: [Egress]
  egress:
    - to: [{namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: kube-system}}, podSelector: {matchLabels: {k8s-app: kube-dns}}}]
      ports: [{protocol: UDP, port: 53}, {protocol: TCP, port: 53}]
    - to: [{ipBlock: {cidr: $EXT/32}}]
      ports: [{protocol: TCP, port: 80}]
EOF2
sleep 5
rec locked_direct_client_2 "$(who "$(seen apps/client-2 http://$EXT/)")"
rec locked_via_proxy_client_2 "$(who "$(seen apps/client-2 http://proxy.egress:8080/)")"
rec locked_other_dest "$(who "$(seen apps/client-2 http://$CPIP:6443/)")"

step "4. Moving the gateway"
k -n egress patch deploy proxy -p '{"spec":{"template":{"spec":{"nodeSelector":{"kubernetes.io/hostname":"egw1-worker2"}}}}}' >/dev/null
k -n egress rollout status deploy/proxy --timeout=120s >/dev/null; sleep 3
rec moved_via_proxy_client_1 "$(who "$(seen apps/client-1 http://proxy.egress:8080/)")"
rec proxy_node_now "$(k -n egress get pod -l app=proxy -o jsonpath='{.items[0].spec.nodeName}')"

echo; echo "results in $OUT"
