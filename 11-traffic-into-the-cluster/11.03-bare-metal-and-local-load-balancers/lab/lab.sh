#!/usr/bin/env bash
# Lesson 11.03 lab: MetalLB in depth on kind (L2 mode). Address pools (autoAssign and choosing a pool),
# running out of addresses, sharing one IP between Services, control-plane exclusion, and failover
# when the announcing node freezes (docker pause), measured from this host.
# Creates the kind cluster "lb3" (1 control plane + 2 workers) and installs MetalLB v0.16.2 from
# k8s/metallb-native-v0.16.2.yaml. No host ports are published: LoadBalancer IPs come from small
# pools on the local kind Docker network, reachable only from this machine.
# Needs: docker, kind, kubectl, jq, curl on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
MLB_CONTROLLER=quay.io/metallb/controller:v0.16.2
MLB_SPEAKER=quay.io/metallb/speaker:v0.16.2
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq curl; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
get() { curl -s -m 3 "$1" 2>/dev/null | grep -q 'Welcome to nginx' && echo ok || echo failed; }
getr() { local r=failed; for _ in $(seq 60); do r=$(get "$1"); [ "$r" = ok ] && break; sleep 1; done; echo $r; }  # stale ARP entries from earlier runs can take a while
ip_of() { k get svc "$1" -o jsonpath='{.status.loadBalancer.ingress[0].ip}'; }
waitip() { for _ in $(seq 40); do [ -n "$(ip_of "$1")" ] && break; sleep 1; done; }

for img in nginx:alpine "$NODE_IMAGE" "$MLB_CONTROLLER" "$MLB_SPEAKER"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name lb3 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name lb3 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 3 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 3 ] || { echo "only $(k get nodes --no-headers | wc -l) of 3 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine "$MLB_CONTROLLER" "$MLB_SPEAKER" --name lb3 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
for _ in $(seq 30); do k get sa default >/dev/null 2>&1 && break; sleep 1; done
SUBNET=$(dk network inspect kind -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' | tr ' ' '\n' | grep -v : | head -1)
GW=$(dk network inspect kind -f '{{range .IPAM.Config}}{{.Gateway}} {{end}}' | tr ' ' '\n' | grep -v : | grep . | head -1)
P2=$(echo "$SUBNET" | cut -d. -f1-2)
k apply -f "$K8S/metallb-native-v0.16.2.yaml" >/dev/null
k -n metallb-system rollout status deploy/controller --timeout=180s >/dev/null
k -n metallb-system rollout status ds/speaker --timeout=180s >/dev/null
for _ in $(seq 60); do  # the validating webhook needs a few seconds before it accepts pools
  cat <<EOF2 | k apply -f - >/dev/null 2>&1 && break
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata: {name: lb3-default, namespace: metallb-system}
spec:
  addresses: [$P2.255.240-$P2.255.243]
---
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata: {name: lb3-reserved, namespace: metallb-system}
spec:
  addresses: [$P2.255.244-$P2.255.245]
  autoAssign: false
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata: {name: lb3-l2, namespace: metallb-system}
EOF2
  sleep 2; done
k apply -f "$K8S/app.yaml" >/dev/null
k rollout status deploy/web --timeout=120s >/dev/null
k rollout status deploy/other --timeout=120s >/dev/null

svc() { local name=$1 app=$2 port=$3; shift 3
  { echo "apiVersion: v1"; echo "kind: Service"; echo "metadata:"; echo "  name: $name"; echo "  annotations: {$*}"
    echo "spec: {type: LoadBalancer, selector: {app: $app}, ports: [{port: $port, targetPort: $port}]}"; } | k apply -f - >/dev/null; }
pool_of() { k get svc "$1" -o jsonpath='{.metadata.annotations.metallb\.io/ip-allocated-from-pool}'; }
announcer() { k get servicel2status -n metallb-system -o json | jq -r --arg s "$1" '.items[] | select(.status.serviceName==$s) | .status.node' | head -1; }

step "1. Pools: automatic and on request"
svc web web 80
waitip web
rec web_pool "$(pool_of web)"
svc web-reserved web 80 "metallb.io/address-pool: lb3-reserved"
waitip web-reserved
rec reserved_pool "$(pool_of web-reserved)"
rec reserved_ip_range "$(case $(ip_of web-reserved) in $P2.255.244|$P2.255.245) echo in-reserved-range;; *) echo other;; esac)"

step "2. Running out of addresses"
for i in 2 3 4; do svc web-$i web 80; waitip web-$i; done
svc web-5 web 80; sleep 8
rec fifth_service "$(k get svc web-5 --no-headers | awk '{print $4}')"
rec fifth_service_event "$(k get events --field-selector involvedObject.name=web-5 -o json | jq -r '.items[].message' | grep -o -i 'no available IPs' | head -1)"
rec reserved_not_used_automatically "$(case $(ip_of web-5) in '') echo yes;; *) echo no;; esac)"
k delete svc web-4 >/dev/null; waitip web-5
rec fifth_after_delete "$( [ -n "$(ip_of web-5)" ] && echo assigned || echo pending)"
k delete svc web-2 web-3 web-5 web-reserved >/dev/null

step "3. Sharing one IP"
SHARED=$P2.255.243
svc web-shared web 80 "metallb.io/allow-shared-ip: demo, metallb.io/loadBalancerIPs: $SHARED"
svc other-shared other 8080 "metallb.io/allow-shared-ip: demo, metallb.io/loadBalancerIPs: $SHARED"
waitip web-shared; waitip other-shared
rec shared_same_ip "$( [ "$(ip_of web-shared)" = "$SHARED" ] && [ "$(ip_of other-shared)" = "$SHARED" ] && echo yes || echo no)"
rec shared_port_80 "$(getr "http://$SHARED/")"
rec shared_port_8080 "$(getr "http://$SHARED:8080/")"
k delete svc web-shared other-shared >/dev/null

step "4. Control-plane exclusion"
rec cp_excluded_label "$(k get node lb3-control-plane -o jsonpath='{.metadata.labels}' | jq -r 'has("node.kubernetes.io/exclude-from-external-load-balancers")')"
rec web_announcer_is_worker "$(case $(announcer web) in lb3-worker|lb3-worker2) echo yes;; *) echo "no: $(announcer web)";; esac)"

step "5. Failover: the announcing node freezes"
LB=$(ip_of web); A=$(announcer web)
rec before_failover "$(getr "http://$LB/")"
dk pause "$A" >/dev/null; T0=$(date +%s); R=failed
for _ in $(seq 90); do R=$(curl -s -m 1 "http://$LB/" | grep -q 'Welcome to nginx' && echo ok || echo failed); [ "$R" = ok ] && break; sleep 1; done
rec failover_seconds "$(( $(date +%s) - T0 ))"
rec after_failover "$R"
B2=""; for _ in $(seq 30); do B2=$(announcer web); [ -n "$B2" ] && [ "$B2" != "$A" ] && break; sleep 1; done
rec new_announcer_differs "$( [ -n "$B2" ] && [ "$B2" != "$A" ] && echo yes || echo "no: $B2")"
dk unpause "$A" >/dev/null
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
sleep 5; rec after_unpause "$(getr "http://$LB/")"

echo; echo "results in $OUT"
