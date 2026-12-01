#!/usr/bin/env bash
# Lesson 20.01 lab: the capstone. A three-tier shop (nginx frontend, a small API, PostgreSQL in a
# StatefulSet with a PersistentVolumeClaim) in namespace shop, behind a platform-owned Gateway
# (Gateway API v1.7.0 + Traefik 3.8) on a MetalLB address, locked down with default-deny
# NetworkPolicies, probes, requests, a PDB and a generated database Secret. Then tested end to end:
# visits counted through the gateway, persistence across a database restart, blocked paths, a
# rolling update under traffic, and where the secret is (and isn't).
# Creates the kind cluster "cap1" (1 control plane + 2 workers). No host ports are published: the
# LoadBalancer IP lives on the local kind Docker network. Host name shop.example.test is only sent as
# an HTTP Host header. The database password is random and never leaves the cluster and work/.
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

for img in nginx:alpine alpine:latest postgres:15-alpine "$NODE_IMAGE" "$MLB_CONTROLLER" "$MLB_SPEAKER" "$TRAEFIK"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name cap1 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name cap1 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 3 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 3 ] || { echo "only $(k get nodes --no-headers | wc -l) of 3 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest postgres:15-alpine "$MLB_CONTROLLER" "$MLB_SPEAKER" "$TRAEFIK" --name cap1 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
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
metadata: {name: cap1-pool, namespace: metallb-system}
spec:
  addresses: [$P2.255.130-$P2.255.135]
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata: {name: cap1-l2, namespace: metallb-system}
EOF2
  sleep 2; done
# hit HOST PATH -> the app name that answered, or the HTTP status code if no app did
hit() { local out code; out=$(curl -s -m 3 -w '\n%{http_code}' -H "Host: $1" "http://$LB$2" 2>/dev/null || true); code=$(echo "$out" | tail -1)
  if echo "$out" | grep -q '^app='; then echo "$out" | head -1 | sed 's/^app=\([^ ]*\).*/\1/'; else echo "$code"; fi; }
shop() { curl -s -m 5 -H 'Host: shop.example.test' "http://$LB$1" 2>/dev/null; }
blocked() { k -n "$1" exec "$2" -- sh -c "nc -z -w 3 $3 $4 && echo open || echo blocked" 2>/dev/null | tail -1; }
k apply --server-side -f "$K8S/gateway-api-v1.7.0-standard-install.yaml" >/dev/null
k wait --for=condition=Established crd/gateways.gateway.networking.k8s.io crd/httproutes.gateway.networking.k8s.io --timeout=60s >/dev/null
k apply -f "$K8S/traefik.yaml" >/dev/null
k -n traefik rollout status deploy/traefik --timeout=180s >/dev/null
for _ in $(seq 60); do LB=$(k -n traefik get svc traefik -o jsonpath='{.status.loadBalancer.ingress[0].ip}'); [ -n "$LB" ] && break; sleep 1; done
for _ in $(seq 60); do [ "$(curl -s -m 2 -o /dev/null -w '%{http_code}' "http://$LB/")" != 000 ] && break; sleep 1; done  # stale ARP entries from earlier runs can take a while

step "1. Deploy the shop"
k create ns shop >/dev/null; for _ in $(seq 30); do k -n shop get sa default >/dev/null 2>&1 && break; sleep 1; done
k -n shop create secret generic db-credentials --from-literal=password="$(openssl rand -hex 16)" >/dev/null
k apply -f "$K8S/db.yaml" -f "$K8S/api.yaml" -f "$K8S/frontend.yaml" -f "$K8S/policies.yaml" -f "$K8S/gateway.yaml" >/dev/null
k -n shop rollout status statefulset/db --timeout=240s >/dev/null
k -n shop rollout status deploy/api --timeout=180s >/dev/null; k -n shop rollout status deploy/frontend --timeout=180s >/dev/null
for _ in $(seq 60); do [ "$(k -n infra get gateway public -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}')" = True ] && break; sleep 1; done
rec gateway_programmed "$(k -n infra get gateway public -o jsonpath='{.status.conditions[?(@.type=="Programmed")].status}')"
for _ in $(seq 60); do shop / | grep -q '^shop frontend' && break; sleep 1; done
rec route_accepted "$(k -n shop get httproute shop -o json | jq -r '[.status.parents[].conditions[] | select(.type=="Accepted")][0].status')"
rec pvc_bound "$(k -n shop get pvc data-db-0 -o jsonpath='{.status.phase}')"
rec ready "db=$(k -n shop get sts db -o jsonpath='{.status.readyReplicas}') api=$(k -n shop get deploy api -o jsonpath='{.status.readyReplicas}') frontend=$(k -n shop get deploy frontend -o jsonpath='{.status.readyReplicas}')"
rec all_have_requests "$(k -n shop get pods -o json | jq -r '[.items[].spec.containers[] | (.resources.requests.cpu != null and .resources.requests.memory != null)] | all')"

step "2. End to end through the gateway"
rec frontend_page "$(shop / | cut -d' ' -f1-2)"
rec api_health "$(shop /api/health | cut -d' ' -f1)"
visit() { shop /api/visits | sed -n 's/^visits=\([0-9]*\).*/\1/p'; }
for _ in $(seq 60); do [ -n "$(visit)" ] && break; sleep 2; done   # first visit creates the table
V1=$(visit); V2=$(visit); V3=$(visit)
rec visits_consecutive "$( [ -n "$V1" ] && [ "$V2" = $((V1+1)) ] && [ "$V3" = $((V2+1)) ] && echo yes || echo "no: $V1,$V2,$V3")"
APIS=$(for _ in $(seq 10); do shop /api/health | sed -n 's/.*api=//p'; done | sort -u | wc -l)
rec api_replicas_answering "$APIS"

step "3. Persistence"
k -n shop delete pod db-0 --wait=true >/dev/null
k -n shop rollout status statefulset/db --timeout=240s >/dev/null
V4=""; for _ in $(seq 60); do V4=$(visit); [ -n "$V4" ] && break; sleep 2; done
rec visits_continue_after_db_restart "$( [ -n "$V4" ] && [ "$V4" -gt "$V3" ] && echo yes || echo "no: $V3 then $V4")"

step "4. Paths that must stay closed"
k run intruder -n default --image=alpine:latest --restart=Never --command -- sleep 3600 >/dev/null
k wait --for=condition=Ready pod/intruder -n default --timeout=120s >/dev/null
rec intruder_to_db "$(blocked default intruder db.shop 5432)"
rec intruder_to_api "$(blocked default intruder api.shop 8080)"
rec intruder_to_frontend "$(blocked default intruder frontend.shop 80)"
rec frontend_to_db "$(blocked shop deploy/frontend db 5432)"
rec frontend_egress_internet "$(blocked shop deploy/frontend 1.1.1.1 443)"
rec secret_in_frontend_env "$(k -n shop exec deploy/frontend -- printenv PGPASSWORD >/dev/null 2>&1 && echo yes || echo no)"
rec secret_in_api_env "$(k -n shop exec deploy/api -- sh -c '[ -n "$PGPASSWORD" ] && echo yes || echo no')"

step "5. A rolling update under traffic"
( set +e; for _ in $(seq 60); do c=$(curl -s -m 2 -o /dev/null -w '%{http_code}' -H 'Host: shop.example.test' "http://$LB/"); echo "${c:-000}"; sleep 0.25; done > "$W/rollout-probe.txt" ) &
PP=$!; sleep 2
k -n shop patch deploy frontend -p '{"spec":{"template":{"metadata":{"annotations":{"lab/rollout":"2"}}}}}' >/dev/null
k -n shop rollout status deploy/frontend --timeout=180s >/dev/null; wait $PP || true
rec rollout_requests "$(wc -l < "$W/rollout-probe.txt")"
rec rollout_failures "$(grep -v -c '^200$' "$W/rollout-probe.txt" || true)"
rec frontend_revision "$(k -n shop get deploy frontend -o jsonpath='{.metadata.annotations.deployment\.kubernetes\.io/revision}')"
rec pdb_allowed "$(k -n shop get pdb frontend -o jsonpath='{.status.disruptionsAllowed}')"

echo; echo "results in $OUT"
