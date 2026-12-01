#!/usr/bin/env bash
# Lesson 11.01 lab: Service type LoadBalancer on kind, with MetalLB (L2 mode) as the "cloud".
# How an external IP gets assigned, the NodePort and ClusterIP underneath, externalTrafficPolicy
# Cluster vs Local (source IP, health check node port, nodes without endpoints, which node
# announces the IP), and cleanup.
# Creates the kind cluster "lb1" (1 control plane + 2 workers) and installs MetalLB v0.16.2 from
# k8s/metallb-native-v0.16.2.yaml. No host ports are published: LoadBalancer IPs come from a small
# pool on the local kind Docker network, reachable only from this machine.
# Needs: docker, kind, kubectl, jq, curl, ip on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
MLB_CONTROLLER=quay.io/metallb/controller:v0.16.2
MLB_SPEAKER=quay.io/metallb/speaker:v0.16.2
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq curl ip; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
nodeip() { dk inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$1"; }
get() { curl -s -m 3 "$1" 2>/dev/null || echo "failed"; }
code() { curl -s -m 3 -o /dev/null -w '%{http_code}' "$1" 2>/dev/null || true; }
lbip() { k get svc web -o jsonpath='{.status.loadBalancer.ingress[0].ip}'; }
waitlb() { for _ in $(seq 60); do [ -n "$(lbip)" ] && break; sleep 1; done; }
waitok() { for _ in $(seq 30); do get "http://$1/" | grep -q '^pod=' && break; sleep 1; done; }

for img in nginx:alpine "$NODE_IMAGE" "$MLB_CONTROLLER" "$MLB_SPEAKER"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name lb1 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name lb1 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 3 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 3 ] || { echo "only $(k get nodes --no-headers | wc -l) of 3 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine "$MLB_CONTROLLER" "$MLB_SPEAKER" --name lb1 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
for _ in $(seq 30); do k get sa default >/dev/null 2>&1 && break; sleep 1; done
W1=$(nodeip lb1-worker); W2=$(nodeip lb1-worker2)

step "0. Before the cloud provider"
k apply -f "$K8S/app.yaml" >/dev/null
k rollout status deploy/web --timeout=120s >/dev/null
sleep 5
rec no_provider_external_ip "$(k get svc web --no-headers | awk '{print $4}')"
rec no_provider_nodeport_allocated "$( [ -n "$(k get svc web -o jsonpath='{.spec.ports[0].nodePort}')" ] && echo yes || echo no)"
rec no_provider_clusterip_allocated "$( [ -n "$(k get svc web -o jsonpath='{.spec.clusterIP}')" ] && echo yes || echo no)"

step "1. MetalLB assigns an external IP"
SUBNET=$(dk network inspect kind -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' | tr ' ' '\n' | grep -v : | head -1)
GW=$(dk network inspect kind -f '{{range .IPAM.Config}}{{.Gateway}} {{end}}' | tr ' ' '\n' | grep -v : | grep . | head -1)
P2=$(echo "$SUBNET" | cut -d. -f1-2)
k apply -f "$K8S/metallb-native-v0.16.2.yaml" >/dev/null
k -n metallb-system rollout status deploy/controller --timeout=180s >/dev/null
k -n metallb-system rollout status ds/speaker --timeout=180s >/dev/null
T0=$(date +%s)
for _ in $(seq 60); do  # the validating webhook needs a few seconds before it accepts pools
  cat <<EOF2 | k apply -f - >/dev/null 2>&1 && break
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata: {name: lb1-pool, namespace: metallb-system}
spec:
  addresses: [$P2.255.200-$P2.255.210]
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata: {name: lb1-l2, namespace: metallb-system}
EOF2
  sleep 2; done
waitlb
rec lb_ip_seconds_after_pool "$(( $(date +%s) - T0 ))"
LB=$(lbip); NP=$(k get svc web -o jsonpath='{.spec.ports[0].nodePort}')
rec lb_ip_assigned "$( [ -n "$LB" ] && echo yes || echo no)"
rec lb_ip_in_pool "$(case $LB in $P2.255.20[0-9]|$P2.255.210) echo yes;; *) echo no;; esac)"
rec lb_ip_on_kind_network "$( [ "$(echo "$LB" | cut -d. -f1-2)" = "$P2" ] && echo yes || echo no)"
rec allocated_by "$(k get svc web -o jsonpath='{.metadata.annotations.metallb\.io/ip-allocated-from-pool}')"
rec published_host_ports_0000 "$(dk ps --filter name=lb1- --format '{{.Ports}}' | grep -c '0\.0\.0\.0' || true)"
# Who answers ARP for the IP? MetalLB's ServiceL2Status, and the MAC in this host's neighbor table.
announcer() { k get servicel2status -n metallb-system -o json | jq -r --arg s web '.items[] | select(.status.serviceName==$s) | .status.node' | head -1; }
macnode() { local mac; mac=$(ip neigh show "$LB" | awk '{for(i=1;i<=NF;i++) if($i=="lladdr") print $(i+1)}')
  for n in lb1-control-plane lb1-worker lb1-worker2; do [ "$(dk inspect -f '{{range .NetworkSettings.Networks}}{{.MacAddress}}{{end}}' $n)" = "$mac" ] && echo $n; done; }

step "2. externalTrafficPolicy: Cluster (the default)"
waitok "$LB"
rec etp_default "$(k get svc web -o jsonpath='{.spec.externalTrafficPolicy}')"
R=$(get "http://$LB/"); rec cluster_lb_response "$(echo "$R" | cut -d' ' -f1 | sed 's/-[a-z0-9]*-[a-z0-9]*$/-*/')"
C=$(echo "$R" | sed 's/.*client=//')
who() { case $1 in "$GW") echo "client (this host)";; "$W1"|"$W2"|"$(nodeip lb1-control-plane)") echo node;; *) echo "other:$1";; esac; }
rec cluster_client_seen "$(who "$C")"
A=$(announcer); rec cluster_announcer_known "$( [ -n "$A" ] && echo yes || echo no)"
rec cluster_arp_matches_announcer "$( [ "$(macnode)" = "$A" ] && echo yes || echo no)"
rec cluster_nodeport_worker2 "$(get "http://$W2:$NP/" | grep -q '^pod=' && echo ok || echo failed)"
rec cluster_hc_nodeport "$(k get svc web -o jsonpath='{.spec.healthCheckNodePort}')"

step "3. externalTrafficPolicy: Local"
k patch svc web -p '{"spec":{"externalTrafficPolicy":"Local"}}' >/dev/null; sleep 8
HC=$(k get svc web -o jsonpath='{.spec.healthCheckNodePort}')
rec local_hc_nodeport_allocated "$( [ -n "$HC" ] && [ "$HC" -gt 0 ] && echo yes || echo no)"
rec local_hc_worker "$(code "http://$W1:$HC/healthz") $(curl -s -m 3 "http://$W1:$HC/healthz" | jq -c '.localEndpoints' 2>/dev/null)"
rec local_hc_worker2 "$(code "http://$W2:$HC/healthz") $(curl -s -m 3 "http://$W2:$HC/healthz" | jq -c '.localEndpoints' 2>/dev/null)"
rec local_nodeport_worker "$(get "http://$W1:$NP/" | grep -q '^pod=' && echo ok || echo failed)"
rec local_nodeport_worker2 "$(get "http://$W2:$NP/" | grep -q '^pod=' && echo ok || echo failed)"
for _ in $(seq 20); do [ "$(announcer)" = lb1-worker ] && break; sleep 1; done
rec local_announcer "$(announcer)"
ip neigh flush "$LB" 2>/dev/null || true
OKS=0; for _ in $(seq 10); do get "http://$LB/" | grep -q '^pod=' && OKS=$((OKS+1)); done
rec local_lb_ok_of_10 "$OKS"
R=$(get "http://$LB/"); rec local_client_seen "$(who "$(echo "$R" | sed 's/.*client=//')")"
k patch svc web -p '{"spec":{"externalTrafficPolicy":"Cluster"}}' >/dev/null; sleep 3
rec back_to_cluster_hc "$(k get svc web -o jsonpath='{.spec.healthCheckNodePort}')"

step "4. Deleting the Service"
k delete svc web >/dev/null; sleep 5
rec deleted_lb_ip_answers "$(get "http://$LB/" | grep -q '^pod=' && echo yes || echo no)"
rec deleted_l2status "$(k get servicel2status -n metallb-system --no-headers 2>/dev/null | wc -l)"

echo; echo "results in $OUT"
