#!/usr/bin/env bash
# Lesson 11.07 lab: Gateway API traffic management with Traefik Proxy v3.8 (Gateway API v1.7.0 standard
# CRDs) behind MetalLB. A 90/10 weighted canary, header matching, a redirect, a path rewrite, request
# and response header changes, request mirroring, a request timeout against a slow backend, and
# retries against a backend that fails every other request.
# Creates the kind cluster "gw2" (1 control plane + 1 worker). No host ports are published: the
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

for img in nginx:alpine alpine:latest "$NODE_IMAGE" "$MLB_CONTROLLER" "$MLB_SPEAKER" "$TRAEFIK"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name gw2 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name gw2 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest "$MLB_CONTROLLER" "$MLB_SPEAKER" "$TRAEFIK" --name gw2 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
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
metadata: {name: gw2-pool, namespace: metallb-system}
spec:
  addresses: [$P2.255.180-$P2.255.185]
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata: {name: gw2-l2, namespace: metallb-system}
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
for d in web-a web-b; do k rollout status deploy/$d --timeout=120s >/dev/null; done; k wait --for=condition=Ready pod/slow pod/flaky --timeout=120s >/dev/null
for _ in $(seq 60); do LB=$(k -n traefik get svc traefik -o jsonpath='{.status.loadBalancer.ingress[0].ip}'); [ -n "$LB" ] && break; sleep 1; done
for _ in $(seq 60); do [ "$(curl -s -m 2 -o /dev/null -w '%{http_code}' "http://$LB/")" != 000 ] && break; sleep 1; done  # stale ARP entries from earlier runs can take a while

rcond() { k get httproute "$1" -o json | jq -r --arg t "$2" '[.status.parents[]?.conditions[]? | select(.type==$t)][0] | "\(.status) \(.reason)"'; }
waithit() { for _ in $(seq 45); do [ "$(hit "$1" "$2")" = "$3" ] && break; sleep 1; done; }
k apply -f "$K8S/gateway.yaml" >/dev/null
for _ in $(seq 60); do [ "$(k get gateway shared -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}')" = True ] && break; sleep 1; done
rec gateway_programmed "$(k get gateway shared -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}')"

step "1. A weighted canary: 90 / 10"
k apply -f "$K8S/route-split.yaml" >/dev/null
for _ in $(seq 45); do case $(hit split.example.test /) in web-a|web-b) break;; esac; sleep 1; done
A=0; Bc=0; for _ in $(seq 200); do case $(hit split.example.test /) in web-a) A=$((A+1));; web-b) Bc=$((Bc+1));; esac; done
rec split_web_a_of_200 "$A"
rec split_web_b_of_200 "$Bc"

step "2. Header matching"
k apply -f "$K8S/route-header.yaml" >/dev/null
waithit header.example.test / web-a
rec header_absent "$(hit header.example.test /)"
rec header_present "$(curl -s -m 3 -H 'Host: header.example.test' -H 'X-Canary: true' http://$LB/ | sed -n 's/^app=\([^ ]*\).*/\1/p')"
rec header_other_value "$(curl -s -m 3 -H 'Host: header.example.test' -H 'X-Canary: false' http://$LB/ | sed -n 's/^app=\([^ ]*\).*/\1/p')"

step "3. Filters"
k apply -f "$K8S/route-filters.yaml" >/dev/null
for _ in $(seq 45); do [ "$(hit filters.example.test /api/x)" = web-a ] && break; sleep 1; done
rec redirect_code "$(curl -s -m 3 -o /dev/null -w '%{http_code}' -H 'Host: filters.example.test' http://$LB/old/page)"
rec redirect_location "$(curl -s -m 3 -o /dev/null -w '%{redirect_url}' -H 'Host: filters.example.test' http://$LB/old/page)"
rec rewrite_uri_seen "$(curl -s -m 3 -H 'Host: filters.example.test' http://$LB/api/users/7 | sed -n 's/.*uri=\([^ ]*\).*/\1/p')"
rec request_header_added "$(curl -s -m 3 -H 'Host: filters.example.test' http://$LB/headers | sed -n 's/.*lab=\(.*\)$/\1/p')"
rec response_header_set "$(curl -s -m 3 -D - -o /dev/null -H 'Host: filters.example.test' http://$LB/headers | tr -d '\r' | awk -F': ' 'tolower($1)=="x-served-by"{print $2}')"
M0=$(k logs deploy/web-b 2>/dev/null | grep -c 'GET /mirror' || true)
for _ in 1 2 3 4 5; do curl -s -m 3 -o /dev/null -H 'Host: filters.example.test' http://$LB/mirror; done; sleep 3
M1=$(k logs deploy/web-b 2>/dev/null | grep -c 'GET /mirror' || true)
rec mirror_client_got "$(hit filters.example.test /mirror)"
rec mirror_copies_at_web_b "$((M1 - M0))"

step "4. Timeouts"
k apply -f "$K8S/route-slow.yaml" >/dev/null
for _ in $(seq 45); do [ "$(curl -s -m 6 -o /dev/null -w '%{http_code}' -H 'Host: slow.example.test' http://$LB/no-timeout)" = 200 ] && break; sleep 1; done
R=$(curl -s -m 10 -o /dev/null -w '%{http_code} %{time_total}' -H 'Host: slow.example.test' http://$LB/no-timeout)
rec no_timeout_code "${R% *}"; rec no_timeout_seconds "$(printf '%.0f' "${R#* }")"
R=$(curl -s -m 10 -o /dev/null -w '%{http_code} %{time_total}' -H 'Host: slow.example.test' http://$LB/with-timeout)
rec timeout_code "${R% *}"; rec timeout_seconds "$(printf '%.0f' "${R#* }")"

step "5. Retries"
k apply -f "$K8S/route-retry.yaml" >/dev/null
for _ in $(seq 45); do curl -s -m 3 -H 'Host: flaky.example.test' http://$LB/no-retry | grep -q '^app=flaky' && break; sleep 1; done
F=0; for _ in $(seq 10); do [ "$(curl -s -m 3 -o /dev/null -w '%{http_code}' -H 'Host: flaky.example.test' http://$LB/no-retry)" = 503 ] && F=$((F+1)); done
rec no_retry_503_of_10 "$F"
O=0; for _ in $(seq 10); do [ "$(curl -s -m 3 -o /dev/null -w '%{http_code}' -H 'Host: flaky.example.test' http://$LB/retry)" = 200 ] && O=$((O+1)); done
rec retry_200_of_10 "$O"
rec retry_route_accepted "$(rcond retry Accepted)"

step "6. Route status"
for r in split header filters slow; do rec ${r}_accepted "$(rcond $r Accepted)"; done

echo; echo "results in $OUT"
