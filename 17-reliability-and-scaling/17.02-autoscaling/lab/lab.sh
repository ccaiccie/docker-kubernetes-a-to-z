#!/usr/bin/env bash
# Lesson 17.02 lab: autoscaling. Installs metrics-server v0.9.1, then scales an nginx Deployment with a
# HorizontalPodAutoscaler under generated load and back down when the load stops, and shows an HPA
# that cannot work because its pods have no CPU requests.
# Creates the kind cluster "scale" (1 control plane + 1 worker). No ports published.
# Needs: docker, kind, kubectl, jq on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
MS_IMAGE=registry.k8s.io/metrics-server/metrics-server:v0.9.1
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
replicas() { k get deploy web -o jsonpath='{.status.replicas}'; }
hpa_events() { k get events --field-selector involvedObject.name="$1",involvedObject.kind=HorizontalPodAutoscaler -o jsonpath='{range .items[*]}{.reason}: {.message}{"\n"}{end}'; }

for img in nginx:alpine alpine:latest "$MS_IMAGE" "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name scale --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name scale >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest "$MS_IMAGE" --name scale >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
for _ in $(seq 30); do k get sa default >/dev/null 2>&1 && break; sleep 1; done

step "1. Before and after metrics-server"
rec top_before "$(k top nodes 2>&1 | grep -o 'Metrics API not available' | head -1)"
T0=$(date +%s)
k apply -f "$K8S/metrics-server-v0.9.1.yaml" >/dev/null
k -n kube-system patch deploy metrics-server --patch-file "$K8S/metrics-server-kind-patch.yaml" >/dev/null
k -n kube-system rollout status deploy/metrics-server --timeout=180s >/dev/null
for _ in $(seq 120); do k top nodes >/dev/null 2>&1 && break; sleep 2; done
rec metrics_seconds "$(( $(date +%s) - T0 ))"
rec apiservice "$(k get apiservice v1beta1.metrics.k8s.io -o jsonpath='{.status.conditions[?(@.type=="Available")].status}')"
rec top_nodes "$(k top nodes --no-headers | wc -l) nodes"
rec raw_api "$(k get --raw /apis/metrics.k8s.io/v1beta1/nodes | jq -r '.kind')"

step "2. A HorizontalPodAutoscaler, idle"
k apply -f "$K8S/web.yaml" >/dev/null; k rollout status deploy/web --timeout=120s >/dev/null
for _ in $(seq 120); do [ -n "$(k get hpa web -o jsonpath='{.status.currentMetrics[0].resource.current.averageUtilization}')" ] && break; sleep 2; done
rec idle_utilization_below_target "$( [ "$(k get hpa web -o jsonpath='{.status.currentMetrics[0].resource.current.averageUtilization}')" -lt 50 ] && echo yes || echo no)"
rec idle_replicas "$(replicas)"
rec hpa_able "$(k get hpa web -o jsonpath='{.status.conditions[?(@.type=="AbleToScale")].status}')"

step "3. Under load"
T0=$(date +%s); k apply -f "$K8S/load.yaml" >/dev/null
MAX=1; for _ in $(seq 150); do R=$(replicas); [ "$R" -gt "$MAX" ] && MAX=$R; [ "$R" -ge 3 ] && break; sleep 2; done
rec scale_up_seconds "$(( $(date +%s) - T0 ))"
sleep 40; for _ in 1 2 3 4 5; do R=$(replicas); [ "$R" -gt "$MAX" ] && MAX=$R; sleep 2; done
rec max_replicas_at_least_3 "$( [ "$MAX" -ge 3 ] && echo yes || echo "no ($MAX)")"
rec max_replicas_within_limit "$( [ "$MAX" -le 6 ] && echo yes || echo no)"
rec peak_replicas "$MAX"
rec scale_up_event "$(hpa_events web | grep -o 'SuccessfulRescale: New size: [0-9]*; reason: cpu resource utilization (percentage of request) above target' | head -1 | sed 's/New size: [0-9]*/New size: N/')"
rec peak_utilization "$(k get hpa web -o jsonpath='{.status.currentMetrics[0].resource.current.averageUtilization}')%"
rec scaling_limited "$(k get hpa web -o jsonpath='{.status.conditions[?(@.type=="ScalingLimited")].status} {.status.conditions[?(@.type=="ScalingLimited")].reason}')"
k top pods -l app=web --no-headers 2>/dev/null | cat > "$W/top-under-load.txt" || true

step "4. Load stops"
k delete -f "$K8S/load.yaml" --wait=false >/dev/null
T0=$(date +%s); for _ in $(seq 200); do [ "$(replicas)" = 1 ] && break; sleep 3; done
rec scale_down_seconds "$(( $(date +%s) - T0 ))"
rec replicas_after "$(replicas)"
rec scale_down_event "$(hpa_events web | grep -o 'SuccessfulRescale: New size: 1; reason: All metrics below target' | head -1)"

step "5. An HPA without CPU requests"
k apply -f "$K8S/norequests.yaml" >/dev/null
E=""; for _ in $(seq 90); do E=$(hpa_events bare); echo "$E" | grep -q 'missing request for cpu' && break; sleep 2; done
rec bare_event "$(echo "$E" | grep -o 'FailedGetResourceMetric: failed to get cpu utilization: missing request for cpu in container web of Pod [a-z0-9-]*' | head -1 | sed 's/Pod [a-z0-9-]*$/Pod bare-.../')"
rec bare_scaling_active "$(k get hpa bare -o jsonpath='{.status.conditions[?(@.type=="ScalingActive")].status}')"

echo; echo "results in $OUT"
