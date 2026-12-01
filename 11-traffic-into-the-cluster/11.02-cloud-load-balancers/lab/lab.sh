#!/usr/bin/env bash
# Lesson 11.02 lab: the Kubernetes side of cloud load balancers, measured on kind with MetalLB.
# Cloud annotations are instructions for one implementation only; loadBalancerClass (ignored by the
# default implementation, immutable, LoadBalancer-only); the cleanup finalizer comes from the cloud
# controller; allocateLoadBalancerNodePorts=false; ipMode; asking for a specific IP the
# recommended way (a provider annotation); loadBalancerSourceRanges as a firewall.
# Creates the kind cluster "lb2" (1 control plane + 1 worker) and installs MetalLB v0.16.2 from
# k8s/metallb-native-v0.16.2.yaml. No host ports are published: LoadBalancer IPs come from a small
# pool on the local kind Docker network, reachable only from this machine.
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
ip_of() { k get svc "$1" -o jsonpath='{.status.loadBalancer.ingress[0].ip}'; }
waitip() { for _ in $(seq 40); do [ -n "$(ip_of "$1")" ] && break; sleep 1; done; }

for img in nginx:alpine "$NODE_IMAGE" "$MLB_CONTROLLER" "$MLB_SPEAKER"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name lb2 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name lb2 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine "$MLB_CONTROLLER" "$MLB_SPEAKER" --name lb2 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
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
metadata: {name: lb2-pool, namespace: metallb-system}
spec:
  addresses: [$P2.255.220-$P2.255.230]
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata: {name: lb2-l2, namespace: metallb-system}
EOF2
  sleep 2; done
k apply -f "$K8S/app.yaml" >/dev/null
k rollout status deploy/web --timeout=120s >/dev/null
for s in web-aws web-azure-internal web-gke-internal web-no-nodeport; do waitip $s; done; sleep 5

step "1. Cloud annotations on a non-cloud implementation"
for s in web-aws web-azure-internal web-gke-internal; do
  rec ${s#web-}_ip "$( [ -n "$(ip_of $s)" ] && echo assigned || echo pending)"
  R=failed; for _ in $(seq 20); do R=$(get "http://$(ip_of $s)/"); [ "$R" = ok ] && break; sleep 1; done  # ARP can take a moment
  rec ${s#web-}_answers "$R"
done
rec aws_annotation_kept "$(k get svc web-aws -o jsonpath='{.metadata.annotations.service\.beta\.kubernetes\.io/aws-load-balancer-scheme}')"
rec azure_internal_ip_same_pool "$(case $(ip_of web-azure-internal) in $P2.255.2[23][0-9]) echo yes;; *) echo no;; esac)"

step "2. loadBalancerClass"
rec other_class_external_ip "$(k get svc web-other-class --no-headers | awk '{print $4}')"
rec other_class_has_nodeport "$( [ -n "$(k get svc web-other-class -o jsonpath='{.spec.ports[0].nodePort}')" ] && echo yes || echo no)"
rec class_immutable "$(k patch svc web-other-class -p '{"spec":{"loadBalancerClass":"example.com/other"}}' 2>&1 | grep -o 'may not change once set' | head -1)"
rec class_on_clusterip "$(k create -f - 2>&1 <<'EOF2' | grep -o "may only be used when .type. is 'LoadBalancer'" | head -1
apiVersion: v1
kind: Service
metadata: {name: web-bad-class}
spec: {type: ClusterIP, loadBalancerClass: example.com/internal-vip, selector: {app: web}, ports: [{port: 80}]}
EOF2
)"
rec class_unprefixed_allowed "$(k create -f - 2>&1 <<'EOF2' | grep -c 'created' || true
apiVersion: v1
kind: Service
metadata: {name: web-plain-class}
spec: {type: LoadBalancer, loadBalancerClass: internal-vip, selector: {app: web}, ports: [{port: 80}]}
EOF2
)"

step "3. Finalizer, NodePorts, ipMode"
rec metallb_finalizers "$(k get svc web-aws -o jsonpath='{.metadata.finalizers}')"
rec no_nodeport_nodeport "$(k get svc web-no-nodeport -o jsonpath='{.spec.ports[0].nodePort}')"
R=failed; for _ in $(seq 20); do R=$(get "http://$(ip_of web-no-nodeport)/"); [ "$R" = ok ] && break; sleep 1; done
rec no_nodeport_answers "$R"
rec ipmode "$(k get svc web-aws -o jsonpath='{.status.loadBalancer.ingress[0].ipMode}')"

step "4. Asking for a specific IP"
WANT=$P2.255.229
cat <<EOF2 | k apply -f - >/dev/null
apiVersion: v1
kind: Service
metadata:
  name: web-fixed-ip
  annotations: {metallb.io/loadBalancerIPs: "$WANT"}
spec: {type: LoadBalancer, selector: {app: web}, ports: [{port: 80}]}
EOF2
waitip web-fixed-ip
rec fixed_ip_matches "$( [ "$(ip_of web-fixed-ip)" = "$WANT" ] && echo yes || echo no)"
R=failed; for _ in $(seq 60); do R=$(get "http://$WANT/"); [ "$R" = ok ] && break; sleep 1; done
rec fixed_ip_answers "$R"
WARN=$(cat <<EOF2 | k apply -f - 2>&1 >/dev/null
apiVersion: v1
kind: Service
metadata: {name: web-legacy-ip}
spec: {type: LoadBalancer, loadBalancerIP: $P2.255.228, selector: {app: web}, ports: [{port: 80}]}
EOF2
)
waitip web-legacy-ip
rec legacy_field_honored "$( [ "$(ip_of web-legacy-ip)" = "$P2.255.228" ] && echo yes || echo no)"
rec legacy_field_warning "$(echo "$WARN" | grep -o -i 'deprecated' | head -1 | grep . || echo none)"

step "5. loadBalancerSourceRanges"
LB=$(ip_of web-aws)
rec ranges_none "$(get "http://$LB/")"
k patch svc web-aws -p '{"spec":{"loadBalancerSourceRanges":["10.0.0.0/8"]}}' >/dev/null; sleep 4
rec ranges_other_net "$(get "http://$LB/")"
k patch svc web-aws -p "{\"spec\":{\"loadBalancerSourceRanges\":[\"$GW/32\"]}}" >/dev/null; sleep 4
rec ranges_this_host "$(get "http://$LB/")"
rec ranges_nodeport_still "$(curl -s -m 3 "http://$(dk inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' lb2-worker):$(k get svc web-aws -o jsonpath='{.spec.ports[0].nodePort}')/" | grep -q 'Welcome to nginx' && echo ok || echo failed)"
k patch svc web-aws --type=json -p '[{"op":"remove","path":"/spec/loadBalancerSourceRanges"}]' >/dev/null

echo; echo "results in $OUT"
