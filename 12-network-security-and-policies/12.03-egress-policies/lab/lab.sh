#!/usr/bin/env bash
# Lesson 12.03 lab: egress policies. Default deny egress (and what it breaks), allowing DNS first,
# CoreDNS by labels, a single dependency by pod label, external hosts by ipBlock, "anything but the
# cluster", the API server behind its Service, and allow-all egress.
# Creates the kind cluster "np3" (1 control plane + 1 worker). No ports published. Two helper nginx
# containers (np3-ext-a, np3-ext-b) on the kind Docker network play "the internet".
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
# fetch NS/POD URL -> ok | blocked | refused | dns | other
fetch() { local out; out=$(k -n "${1%%/*}" exec "${1##*/}" -- sh -c "timeout 25 wget -T 3 -q -O- '$2' 2>&1 | head -c 300" 2>&1 || true)
  if echo "$out" | grep -q 'Welcome to nginx'; then echo ok
  elif echo "$out" | grep -qi 'timed out'; then echo blocked
  elif echo "$out" | grep -qi 'refused'; then echo refused
  elif echo "$out" | grep -qi 'bad address'; then echo dns
  else echo "other: $(echo "$out" | tr '\n' ' ' | head -c 60)"; fi; }
# dns -> ok if the client can resolve the api Service, else fails
dns() { local out; out=$(k -n app exec client -- sh -c "timeout 20 nslookup api.app.svc.cluster.local 2>&1" 2>&1 || true)
  if echo "$out" | grep -q '^Name:'; then echo ok; else echo fails; fi; }
# tcp HOST PORT -> open | closed (a TCP connect from the client, 3 s timeout)
tcp() { local out; out=$(k -n app exec client -- sh -c "nc -z -w 3 $1 $2 && echo open || echo closed" 2>&1 || true); echo "$out" | tail -1; }
matrix() { echo "dns=$(dns) api=$(fetch app/client http://api) other=$(fetch app/client http://web.other) ext-a=$(fetch app/client http://$EXTA) ext-b=$(fetch app/client http://$EXTB)"; }
settle() { sleep 4; }
clean() { k -n app get networkpolicy -o name | grep -v -x -e networkpolicy.networking.k8s.io/default-deny-egress -e networkpolicy.networking.k8s.io/allow-dns -e networkpolicy.networking.k8s.io/client-to-api | xargs -r kubectl -n app delete >/dev/null; settle; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name np3 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name np3 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name np3 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
# "The internet": two nginx containers on the kind Docker network, outside the cluster, no published ports.
for x in a b; do dk run -d --name np3-ext-$x --label techtohire.lab=12.03 --network kind nginx:alpine >/dev/null; done
EXTA=$(dk inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' np3-ext-a)
EXTB=$(dk inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' np3-ext-b)
k apply -f "$K8S/app.yaml" >/dev/null
for ns in app other; do for _ in $(seq 30); do k -n $ns get sa default >/dev/null 2>&1 && break; sleep 1; done; done
k apply -f "$K8S/app.yaml" >/dev/null
k -n app rollout status deploy/api --timeout=180s >/dev/null; k -n other rollout status deploy/web --timeout=180s >/dev/null
k -n app wait --for=condition=Ready pod/client --timeout=120s >/dev/null; k -n other wait --for=condition=Ready pod/visitor --timeout=120s >/dev/null
APIIP=$(k -n app get pod -l app=api -o jsonpath='{.items[0].status.podIP}')
CP=$(k get endpointslice -n default -l kubernetes.io/service-name=kubernetes -o jsonpath='{.items[0].endpoints[0].addresses[0]}')
CPPORT=$(k get endpointslice -n default -l kubernetes.io/service-name=kubernetes -o jsonpath='{.items[0].ports[0].port}')

step "0. No policy"
rec open_matrix "$(matrix)"
PC=$(k get node np3-worker -o jsonpath='{.spec.podCIDR}' | cut -d. -f1-2)
rec ext_outside_pod_range "$(case $EXTA in "$PC".*) echo no;; *) echo yes;; esac)"
rec api_service_vs_endpoint "$(k get svc kubernetes -n default -o jsonpath='{.spec.ports[0].port}') -> $CPPORT"
rec open_apiserver "$(tcp kubernetes.default.svc 443)"

step "1. Default deny egress"
k apply -f "$K8S/default-deny-egress.yaml" >/dev/null; settle
rec deny_matrix "$(matrix)"
rec deny_api_podip "$(fetch app/client http://$APIIP)"
rec deny_visitor_to_api "$(fetch other/visitor http://api.app)"
rec deny_apiserver "$(tcp kubernetes.default.svc 443)"

step "2. Allow DNS first"
k apply -f "$K8S/allow-dns.yaml" >/dev/null; settle
rec dns_matrix "$(matrix)"

step "3. Allow the one dependency"
k apply -f "$K8S/client-to-api.yaml" >/dev/null; settle
rec dep_matrix "$(matrix)"
rec dep_api_podip "$(fetch app/client http://$APIIP)"

step "4. One external host by ipBlock"
cat <<EOF2 | k apply -f - >/dev/null
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: client-to-ext-a, namespace: app}
spec:
  podSelector: {matchLabels: {app: client}}
  policyTypes: [Egress]
  egress:
    - to: [{ipBlock: {cidr: $EXTA/32}}]
      ports: [{protocol: TCP, port: 80}]
EOF2
settle
rec ext_matrix "$(matrix)"
clean

step "5. Anything except the cluster"
PODCIDR=$(k get node np3-worker -o jsonpath='{.spec.podCIDR}' | cut -d. -f1-2).0.0/16
cat <<EOF2 | k apply -f - >/dev/null
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: client-to-internet, namespace: app}
spec:
  podSelector: {matchLabels: {app: client}}
  policyTypes: [Egress]
  egress:
    - to: [{ipBlock: {cidr: 0.0.0.0/0, except: [$PODCIDR]}}]
EOF2
settle
rec internet_except "$PODCIDR"
rec internet_matrix "$(matrix)"
rec internet_web_podip "$(fetch app/client http://$(k -n other get pod -l app=web -o jsonpath='{.items[0].status.podIP}'))"
clean

step "6. The API server behind its Service"
for p in 443 "$CPPORT"; do
cat <<EOF2 | k apply -f - >/dev/null
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: client-to-apiserver, namespace: app}
spec:
  podSelector: {matchLabels: {app: client}}
  policyTypes: [Egress]
  egress:
    - to: [{ipBlock: {cidr: $CP/32}}]
      ports: [{protocol: TCP, port: $p}]
EOF2
settle
rec apiserver_policy_port_$p "$(tcp kubernetes.default.svc 443)"
done
clean

step "7. Allow all egress"
cat <<'EOF2' | k apply -f - >/dev/null
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: allow-all-egress, namespace: app}
spec:
  podSelector: {}
  policyTypes: [Egress]
  egress: [{}]
EOF2
settle
rec allow_all_matrix "$(matrix)"
clean
rec final_policies "$(k -n app get networkpolicy -o name | sed 's#.*/##' | sort | paste -sd,)"

echo; echo "results in $OUT"
