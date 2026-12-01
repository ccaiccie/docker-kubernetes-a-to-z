#!/usr/bin/env bash
# Lesson 11.06 lab: Gateway API for beginners, with the v1.7.0 standard CRDs and Traefik Proxy v3.8 as
# the Gateway controller behind a MetalLB LoadBalancer IP. GatewayClass and Gateway status, a Gateway
# that only accepts routes from labelled namespaces, HTTPRoutes owned by app namespaces, route status
# conditions, a cross-namespace backend and ReferenceGrant, and path matching.
# Creates the kind cluster "gw1" (1 control plane + 1 worker). No host ports are published: the
# LoadBalancer IP lives on the local kind Docker network. Host names under example.test are sent as
# Host headers.
# Needs: docker, kind, kubectl, jq, curl on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
MLB_CONTROLLER=quay.io/metallb/controller:v0.16.2
MLB_SPEAKER=quay.io/metallb/speaker:v0.16.2
TRAEFIK=traefik:v3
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

for img in nginx:alpine "$NODE_IMAGE" "$MLB_CONTROLLER" "$MLB_SPEAKER" "$TRAEFIK"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name gw1 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name gw1 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine "$MLB_CONTROLLER" "$MLB_SPEAKER" "$TRAEFIK" --name gw1 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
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
metadata: {name: gw1-pool, namespace: metallb-system}
spec:
  addresses: [$P2.255.170-$P2.255.175]
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata: {name: gw1-l2, namespace: metallb-system}
EOF2
  sleep 2; done
# hit HOST PATH -> the app name that answered, or the HTTP status code if no app did
hit() { local out code; out=$(curl -s -m 3 -w '\n%{http_code}' -H "Host: $1" "http://$LB$2" 2>/dev/null || true); code=$(echo "$out" | tail -1)
  if echo "$out" | grep -q '^app='; then echo "$out" | head -1 | sed 's/^app=\([^ ]*\).*/\1/'; else echo "$code"; fi; }
cond() { k get "$1" -n "$2" "$3" -o json | jq -r --arg t "$4" '[.status.conditions[]? | select(.type==$t)][0] | "\(.status) \(.reason)"'; }
rcond() { k get httproute -n "$1" "$2" -o json | jq -r --arg t "$3" '[.status.parents[]?.conditions[]? | select(.type==$t)][0] | "\(.status) \(.reason)"'; }
waithit() { for _ in $(seq 45); do [ "$(hit "$1" "$2")" = "$3" ] && break; sleep 1; done; }
k apply --server-side -f "$K8S/gateway-api-v1.7.0-standard-install.yaml" >/dev/null
k wait --for=condition=Established crd/gateways.gateway.networking.k8s.io crd/httproutes.gateway.networking.k8s.io --timeout=60s >/dev/null
k apply -f "$K8S/traefik.yaml" >/dev/null
k apply -f "$K8S/apps.yaml" >/dev/null
k -n traefik rollout status deploy/traefik --timeout=180s >/dev/null
for ns_d in app-a/web-a app-b/web-b shared/web-c; do k -n ${ns_d%/*} rollout status deploy/${ns_d#*/} --timeout=120s >/dev/null; done
for _ in $(seq 60); do LB=$(k -n traefik get svc traefik -o jsonpath='{.status.loadBalancer.ingress[0].ip}'); [ -n "$LB" ] && break; sleep 1; done
for _ in $(seq 60); do [ "$(curl -s -m 2 -o /dev/null -w '%{http_code}' "http://$LB/")" != 000 ] && break; sleep 1; done  # stale ARP entries from earlier runs can take a while

step "0. The API and the class"
rec crd_count "$(k get crd -o name | grep -c 'gateway.networking.k8s.io')"
rec bundle_version "$(k get crd gateways.gateway.networking.k8s.io -o jsonpath='{.metadata.annotations.gateway\.networking\.k8s\.io/bundle-version}')"
rec channel "$(k get crd gateways.gateway.networking.k8s.io -o jsonpath='{.metadata.annotations.gateway\.networking\.k8s\.io/channel}')"
for _ in $(seq 60); do [ "$(k get gatewayclass traefik -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}')" = True ] && break; sleep 1; done
rec gatewayclass_accepted "$(k get gatewayclass traefik -o json | jq -r '[.status.conditions[] | select(.type=="Accepted")][0] | "\(.status) \(.reason)"')"
rec gatewayclass_scope "$(k api-resources --api-group=gateway.networking.k8s.io --no-headers | awk '$1=="gatewayclasses"{print $(NF-1)}')"

step "1. The Gateway"
k apply -f "$K8S/gateway.yaml" >/dev/null
for _ in $(seq 60); do [ "$(k -n infra get gateway shared -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}')" = True ] && break; sleep 1; done
rec gateway_accepted "$(cond gateway infra shared Accepted)"
rec gateway_programmed "$(cond gateway infra shared Programmed)"
rec gateway_address_is_lb "$( [ "$(k -n infra get gateway shared -o jsonpath='{.status.addresses[0].value}')" = "$LB" ] && echo yes || echo no)"
rec listener_attached_before "$(k -n infra get gateway shared -o jsonpath='{.status.listeners[0].attachedRoutes}')"
rec before_routes "$(hit a.example.test /)"

step "2. An HTTPRoute from an allowed namespace"
k apply -f "$K8S/route-a.yaml" >/dev/null
waithit a.example.test / web-a
rec route_a "$(hit a.example.test /)"
rec route_a_accepted "$(rcond app-a route-a Accepted)"
rec route_a_resolved "$(rcond app-a route-a ResolvedRefs)"
for _ in $(seq 20); do [ "$(k -n infra get gateway shared -o jsonpath='{.status.listeners[0].attachedRoutes}')" = 1 ] && break; sleep 1; done
rec listener_attached_after "$(k -n infra get gateway shared -o jsonpath='{.status.listeners[0].attachedRoutes}')"
rec other_host "$(hit nobody.example.test /)"

step "3. A route from a namespace that isn't allowed"
k apply -f "$K8S/route-b.yaml" >/dev/null; sleep 6
rec route_b_unlabelled "$(hit b.example.test /)"
rec route_b_accepted "$(rcond app-b route-b Accepted)"
k label ns app-b shared-gateway-access=true >/dev/null
waithit b.example.test / web-b
rec route_b_labelled "$(hit b.example.test /)"
for _ in $(seq 20); do [ "$(rcond app-b route-b Accepted | cut -d' ' -f1)" = True ] && break; sleep 1; done
rec route_b_accepted_after "$(rcond app-b route-b Accepted)"

step "4. A backend in another namespace"
k apply -f "$K8S/route-cross.yaml" >/dev/null; sleep 6
rec cross_without_grant "$(hit a.example.test /shared)"
rec cross_resolved_without "$(rcond app-a route-cross ResolvedRefs)"
k apply -f "$K8S/referencegrant.yaml" >/dev/null
waithit a.example.test /shared web-c
rec cross_with_grant "$(hit a.example.test /shared)"
for _ in $(seq 20); do [ "$(rcond app-a route-cross ResolvedRefs | cut -d' ' -f1)" = True ] && break; sleep 1; done
rec cross_resolved_with "$(rcond app-a route-cross ResolvedRefs)"
rec cross_rest_of_host "$(hit a.example.test /other)"

step "5. Path matching"
k apply -f "$K8S/route-paths.yaml" >/dev/null
waithit paths.example.test /a web-a
rec path_prefix "$(hit paths.example.test /a/x)"
rec path_prefix_partial "$(hit paths.example.test /ab)"
rec path_exact "$(hit paths.example.test /exact)"
rec path_exact_sub "$(hit paths.example.test /exact/x)"
rec route_kinds_on_listener "$(k -n infra get gateway shared -o jsonpath='{.status.listeners[0].supportedKinds[*].kind}')"

echo; echo "results in $OUT"
