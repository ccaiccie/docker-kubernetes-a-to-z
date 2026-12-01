#!/usr/bin/env bash
# Lesson 11.08 lab: exposing non-HTTP traffic with Gateway API v1.7.0 and Traefik Proxy v3.8 behind
# MetalLB. A Gateway with HTTP, TLS passthrough, TCP and UDP listeners; a TCPRoute to a plain TCP
# service; a TLSRoute that passes TLS through to a backend that terminates it itself (verified with
# the backend's own certificate); a GRPCRoute's status; and a UDPRoute the controller doesn't
# implement.
# Creates the kind cluster "gw3" (1 control plane + 1 worker). No host ports are published: the
# LoadBalancer IP lives on the local kind Docker network. The backend certificate is a throwaway
# self-signed one for pass.example.test, created in work/ and deleted by cleanup.
# Needs: docker, kind, kubectl, jq, curl, openssl on PATH.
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
for c in docker kind kubectl jq curl openssl; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
get() { curl -s -m 3 "$1" 2>/dev/null | grep -q 'Welcome to nginx' && echo ok || echo failed; }
ip_of() { k get svc "$1" -o jsonpath='{.status.loadBalancer.ingress[0].ip}'; }
waitip() { for _ in $(seq 40); do [ -n "$(ip_of "$1")" ] && break; sleep 1; done; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE" "$MLB_CONTROLLER" "$MLB_SPEAKER" "$TRAEFIK"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name gw3 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name gw3 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest "$MLB_CONTROLLER" "$MLB_SPEAKER" "$TRAEFIK" --name gw3 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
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
metadata: {name: gw3-pool, namespace: metallb-system}
spec:
  addresses: [$P2.255.190-$P2.255.195]
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata: {name: gw3-l2, namespace: metallb-system}
EOF2
  sleep 2; done
# hit HOST PATH -> the app name that answered, or the HTTP status code if no app did
hit() { local out code; out=$(curl -s -m 3 -w '\n%{http_code}' -H "Host: $1" "http://$LB$2" 2>/dev/null || true); code=$(echo "$out" | tail -1)
  if echo "$out" | grep -q '^app='; then echo "$out" | head -1 | sed 's/^app=\([^ ]*\).*/\1/'; else echo "$code"; fi; }
cond() { k get "$1" -n "$2" "$3" -o json | jq -r --arg t "$4" '[.status.conditions[]? | select(.type==$t)][0] | "\(.status) \(.reason)"'; }
lcond() { k get gateway shared -o json | jq -r --arg l "$1" --arg t "$2" '[.status.listeners[]? | select(.name==$l) | .conditions[]? | select(.type==$t)][0] | "\(.status) \(.reason)"'; }
lkinds() { k get gateway shared -o json | jq -r --arg l "$1" '[.status.listeners[]? | select(.name==$l) | .supportedKinds[]?.kind] | join(",")'; }
rcond() { k get "$1" "$2" -o json | jq -r --arg t "$3" '[.status.parents[]?.conditions[]? | select(.type==$t)][0] | if . == null then "no status" else "\(.status) \(.reason)" end'; }
tcpsay() { exec 3<>"/dev/tcp/$LB/9000" || { echo failed; return; }; echo "$1" >&3; local r=""; read -r -t 5 r <&3 || true; exec 3>&-; echo "${r:-no reply}"; }
k apply --server-side -f "$K8S/gateway-api-v1.7.0-standard-install.yaml" >/dev/null
k wait --for=condition=Established crd/gateways.gateway.networking.k8s.io crd/tcproutes.gateway.networking.k8s.io crd/tlsroutes.gateway.networking.k8s.io --timeout=60s >/dev/null
k apply -f "$K8S/traefik.yaml" >/dev/null
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 30 -subj "/CN=secure-web backend" \
  -addext "subjectAltName=DNS:pass.example.test" -keyout "$W/backend.key" -out "$W/backend.crt" >/dev/null 2>&1
k create secret tls secure-web-tls --cert="$W/backend.crt" --key="$W/backend.key" >/dev/null
k apply -f "$K8S/apps.yaml" >/dev/null
k -n traefik rollout status deploy/traefik --timeout=180s >/dev/null
k wait --for=condition=Ready pod/tcp-echo pod/secure-web --timeout=120s >/dev/null
for _ in $(seq 60); do LB=$(k -n traefik get svc traefik -o jsonpath='{.status.loadBalancer.ingress[0].ip}'); [ -n "$LB" ] && break; sleep 1; done
for _ in $(seq 60); do [ "$(curl -s -m 2 -o /dev/null -w '%{http_code}' "http://$LB/")" != 000 ] && break; sleep 1; done  # stale ARP entries from earlier runs can take a while
k apply -f "$K8S/gateway.yaml" >/dev/null
for _ in $(seq 60); do [ "$(k get gateway shared -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}')" != "" ] && break; sleep 1; done
sleep 5

step "1. Listeners"
rec gateway_programmed "$(k get gateway shared -o json | jq -r '[.status.conditions[] | select(.type=="Programmed")][0] | "\(.status) \(.reason)"')"
for l in http tls-passthrough tcp udp; do rec listener_${l//-/_}_programmed "$(lcond $l Programmed)"; rec listener_${l//-/_}_kinds "$(lkinds $l)"; done

step "2. TCPRoute"
k apply -f "$K8S/routes.yaml" >/dev/null
for _ in $(seq 45); do tcpsay probe | grep -q '^app=tcp-echo' && break; sleep 1; done
rec tcp_reply "$(tcpsay hello-gateway)"
for _ in $(seq 20); do [ "$(rcond tcproute tcp-echo Accepted)" != "no status" ] && break; sleep 1; done
rec tcproute_accepted "$(rcond tcproute tcp-echo Accepted)"

step "3. TLSRoute (passthrough)"
for _ in $(seq 45); do curl -s -m 3 --resolve pass.example.test:443:$LB --cacert "$W/backend.crt" https://pass.example.test/ | grep -q '^app=secure-web' && break; sleep 1; done
rec passthrough_reply "$(curl -s -m 3 --resolve pass.example.test:443:$LB --cacert "$W/backend.crt" https://pass.example.test/)"
rec passthrough_cert_subject "$(echo | openssl s_client -connect "$LB:443" -servername pass.example.test 2>/dev/null | openssl x509 -noout -subject | sed 's/^subject= *//')"
for _ in $(seq 20); do [ "$(rcond tlsroute secure-web Accepted)" != "no status" ] && break; sleep 1; done
rec tlsroute_accepted "$(rcond tlsroute secure-web Accepted)"
rec passthrough_other_sni "$(curl -s -m 3 -o /dev/null -w '%{http_code}' --resolve other.example.test:443:$LB -k https://other.example.test/ 2>/dev/null)"
rec other_sni_cert "$(curl -skv -m 3 -o /dev/null --resolve other.example.test:443:$LB https://other.example.test/ 2>&1 | sed -n 's/^\*  *subject: *//p' | head -1)"

step "4. GRPCRoute and UDPRoute"
for _ in $(seq 20); do [ "$(rcond grpcroute grpc Accepted)" != "no status" ] && break; sleep 1; done
rec grpcroute_accepted "$(rcond grpcroute grpc Accepted)"
rec grpcroute_resolved "$(rcond grpcroute grpc ResolvedRefs)"
sleep 5
rec udproute_status "$(rcond udproute udp Accepted)"
rec udp_listener_attached "$(k get gateway shared -o json | jq -r '[.status.listeners[]? | select(.name=="udp") | .attachedRoutes][0]')"

echo; echo "results in $OUT"
