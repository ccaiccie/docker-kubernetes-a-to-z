#!/usr/bin/env bash
# Lesson 17.01 lab: liveness, readiness and startup probes. A liveness probe restarting a broken
# container, a readiness probe taking a pod out of a Service (and putting it back) without a restart,
# and a slow starter killed by its liveness probe unless a startup probe protects it.
# Creates the kind cluster "probes" (1 node). No ports published.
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
restarts() { k get pod "$1" -o jsonpath='{.status.containerStatuses[0].restartCount}'; }
ready_eps() { k get endpointslice -l kubernetes.io/service-name=web -o json | jq '[.items[].endpoints[] | select(.conditions.ready==true)] | length'; }
events_of() { k get events --field-selector involvedObject.name="$1" -o jsonpath='{range .items[*]}{.reason}: {.message}{"\n"}{end}'; }

for img in nginx:alpine "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name probes --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name probes >/dev/null 2>&1; sleep 5
done
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine --name probes >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
for _ in $(seq 30); do k get sa default >/dev/null 2>&1 && break; sleep 1; done

step "1. Liveness: restart a broken container"
k apply -f "$K8S/liveness.yaml" >/dev/null; k wait --for=condition=Ready pod/live --timeout=120s >/dev/null; sleep 4
rec live_restarts_before "$(restarts live)"
k exec live -- rm /usr/share/nginx/html/index.html
rec live_status_after_break "$(k exec live -- wget -q -S -O /dev/null http://127.0.0.1/ 2>&1 | grep -o 'HTTP/1.1 [0-9]*' | head -1)"
T0=$(date +%s); for _ in $(seq 60); do [ "$(restarts live)" -ge 1 ] && break; sleep 1; done
rec live_restart_seconds "$(( $(date +%s) - T0 ))"
rec live_restarts_after "$(restarts live)"
k wait --for=condition=Ready pod/live --timeout=60s >/dev/null
rec live_index_back "$(k exec live -- sh -c 'test -f /usr/share/nginx/html/index.html && echo restored')"
E=$(events_of live)
rec live_event_failed "$(echo "$E" | grep -o 'Liveness probe failed: HTTP probe failed with statuscode: 403' | head -1)"
rec live_event_restart "$(echo "$E" | grep -o 'Container web failed liveness probe, will be restarted' | head -1)"
rec live_last_reason "$(k get pod live -o jsonpath='{.status.containerStatuses[0].lastState.terminated.reason}')"

step "2. Readiness: out of the Service and back, no restart"
k apply -f "$K8S/readiness.yaml" >/dev/null; k rollout status deploy/web --timeout=120s >/dev/null
for _ in $(seq 30); do [ "$(ready_eps)" = 2 ] && break; sleep 1; done
rec ready_endpoints_start "$(ready_eps)"
P=$(k get pods -l app=web -o jsonpath='{.items[0].metadata.name}')
k exec "$P" -- rm /tmp/ready
T0=$(date +%s); for _ in $(seq 60); do [ "$(ready_eps)" = 1 ] && break; sleep 1; done
rec unready_seconds "$(( $(date +%s) - T0 ))"
rec ready_endpoints_after_fail "$(ready_eps)"
rec unready_pod_ready_condition "$(k get pod "$P" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')"
rec unready_pod_phase "$(k get pod "$P" -o jsonpath='{.status.phase}')"
rec unready_pod_restarts "$(restarts "$P")"
rec unready_pod_still_serves "$(k exec "$P" -- wget -q -O- http://127.0.0.1/ | grep -q 'Welcome to nginx' && echo yes || echo no)"
rec unready_event "$(events_of "$P" | grep -o 'Readiness probe failed' | head -1)"
k exec "$P" -- touch /tmp/ready
T0=$(date +%s); for _ in $(seq 60); do [ "$(ready_eps)" = 2 ] && break; sleep 1; done
rec ready_again_seconds "$(( $(date +%s) - T0 ))"
rec ready_endpoints_end "$(ready_eps)"

step "3. Readiness protects a rolling update"
k patch deploy web --patch-file "$K8S/broken-release.yaml" >/dev/null
sleep 15
rec rollout_status "$(k rollout status deploy/web --timeout=20s 2>&1 | grep -o 'timed out waiting\|successfully rolled out' | head -1)"
rec rollout_new_pods_ready "$(k get pods -l app=web -o json | jq '[.items[] | select(.spec.containers[0].command[2] | startswith("exec")) | .status.conditions[] | select(.type=="Ready") | .status] | join(",")' -r)"
rec rollout_old_pods_serving "$(ready_eps)"
rec rollout_pods_total "$(k get pods -l app=web --no-headers | wc -l)"
k rollout undo deploy/web >/dev/null; k rollout status deploy/web --timeout=120s >/dev/null
for _ in $(seq 30); do [ "$(ready_eps)" = 2 ] && [ "$(k get pods -l app=web --no-headers | wc -l)" = 2 ] && break; sleep 1; done
rec after_undo "$(ready_eps) ready, $(k get pods -l app=web --no-headers | wc -l) pods"

step "4. A slow starter: liveness alone vs a startup probe"
T0=$(date +%s); k apply -f "$K8S/slow-start.yaml" >/dev/null
k wait --for=condition=Ready pod/slow-with-startup --timeout=120s >/dev/null
rec with_startup_ready_seconds "$(( $(date +%s) - T0 ))"
rec with_startup_restarts "$(restarts slow-with-startup)"
for _ in $(seq 90); do [ "$(restarts slow-no-startup)" -ge 2 ] && break; sleep 1; done
rec no_startup_restarts_at_least_2 "$( [ "$(restarts slow-no-startup)" -ge 2 ] && echo yes || echo no)"
rec no_startup_event "$(events_of slow-no-startup | grep -o 'Liveness probe failed: dial tcp [0-9.]*:80: connect: connection refused' | sed 's/[0-9.]*:80/IP:80/' | head -1)"
sleep 30
rec with_startup_restarts_later "$(restarts slow-with-startup)"

echo; echo "results in $OUT"
