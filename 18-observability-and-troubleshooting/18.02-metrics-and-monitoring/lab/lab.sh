#!/usr/bin/env bash
# Lesson 18.02 lab: metrics and monitoring without a monitoring stack. Reads the API server's and
# kubelet's own Prometheus-format metrics (counters, gauges, histograms, stability levels), cAdvisor
# and probe metrics, who may read /metrics, a tiny app that exposes its own metrics, and the
# Metrics API (metrics-server v0.9.1) behind kubectl top.
# Creates the kind cluster "mon1" (1 control plane + 1 worker). No ports published.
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
  kd create cluster --name mon1 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name mon1 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest "$MS_IMAGE" --name mon1 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
for _ in $(seq 30); do k get sa default >/dev/null 2>&1 && break; sleep 1; done

k apply -f "$K8S/apps.yaml" >/dev/null
k wait --for=condition=Ready pod/busy pod/app-metrics pod/scraper --timeout=120s >/dev/null
api() { k get --raw /metrics; }

step "1. The API server's own metrics"
api | cat > "$W/api1.txt"
rec api_metric_families "$( [ "$(grep -c '^# TYPE' "$W/api1.txt")" -gt 100 ] && echo 'over 100' || echo few)"
rec api_request_total_type "$(grep '^# TYPE apiserver_request_total ' "$W/api1.txt" | awk '{print $4}')"
rec api_request_total_stability "$(grep '^# HELP apiserver_request_total ' "$W/api1.txt" | grep -o '\[[A-Z]*\]')"
rec api_request_total_labels "$(grep -m1 '^apiserver_request_total{' "$W/api1.txt" | grep -o '[a-z_]*=' | tr -d = | sort | paste -sd,)"
lists() { awk '/^apiserver_request_total\{/ && /resource="pods"/ && /verb="LIST"/ {s+=$2} END {printf "%d", s}' "$1"; }
B1=$(lists "$W/api1.txt")
for _ in $(seq 50); do k get pods >/dev/null; done
api | cat > "$W/api2.txt"
B2=$(lists "$W/api2.txt")
rec counter_delta_after_50_lists "$(( B2 - B1 ))"
rec hist_type "$(grep '^# TYPE apiserver_request_duration_seconds ' "$W/api2.txt" | awk '{print $4}')"
L=$(awk '/^apiserver_request_duration_seconds_bucket\{/ && /resource="pods"/ && /verb="LIST"/ && /scope="namespace"/' "$W/api2.txt" | head -40)
rec hist_buckets "$(echo "$L" | grep -o 'le="[^"]*"' | sort -u | wc -l)"
INF=$(echo "$L" | awk '!f && /le="\+Inf"/ {print $2; f=1}')
CNT=$(awk '/^apiserver_request_duration_seconds_count\{/ && /resource="pods"/ && /verb="LIST"/ && /scope="namespace"/ {print $2; exit}' "$W/api2.txt")
rec hist_inf_equals_count "$( [ -n "$INF" ] && [ "$INF" = "$CNT" ] && echo yes || echo "no: $INF vs $CNT")"
rec gauge_type "$(grep '^# TYPE process_resident_memory_bytes ' "$W/api2.txt" | awk '{print $4}')"

step "2. Kubelet, cAdvisor and probe metrics"
NODE=mon1-worker
k get --raw /api/v1/nodes/$NODE/proxy/metrics | cat > "$W/kubelet.txt"
RP=$(grep '^kubelet_running_pods ' "$W/kubelet.txt" | awk '{print $2}')
ACTUAL=$(k get pods -A --field-selector spec.nodeName=$NODE,status.phase=Running --no-headers | wc -l)
rec kubelet_running_pods_matches "$( [ "$RP" = "$ACTUAL" ] && echo yes || echo "no: $RP vs $ACTUAL")"
cpu() { k get --raw /api/v1/nodes/$NODE/proxy/metrics/cadvisor | awk '!f && /^container_cpu_usage_seconds_total\{/ && /pod="busy"/ && /container="busy"/ {print $2; f=1}'; }
C1=$(cpu); C2=$C1
# cAdvisor refreshes container stats on its own housekeeping interval, so re-read for up to 30 s
for _ in $(seq 10); do sleep 3; C2=$(cpu); awk -v a="$C1" -v b="$C2" 'BEGIN{exit !(b>a && a!="")}' && break; done
rec cadvisor_cpu_counter_grows "$(awk -v a="$C1" -v b="$C2" 'BEGIN{print (b>a && a!="") ? "yes" : "no"}')"
rec probe_metric "$(k get --raw /api/v1/nodes/$NODE/proxy/metrics/probes | awk '/^prober_probe_total\{/ && /pod="busy"/' | grep -o 'probe_type="[A-Za-z]*"\|result="[a-z]*"' | sort -u | paste -sd' ' || true)"

step "3. Who may read /metrics"
k create sa nobody >/dev/null; k create sa prometheus >/dev/null
k create clusterrolebinding prometheus-metrics --clusterrole=metrics-reader --serviceaccount=default:prometheus >/dev/null
rec nobody_can_read "$(k auth can-i get /metrics --as=system:serviceaccount:default:nobody 2>/dev/null || true)"
rec prometheus_can_read "$(k auth can-i get /metrics --as=system:serviceaccount:default:prometheus 2>/dev/null || true)"
rec nobody_raw "$(k get --raw /metrics --as=system:serviceaccount:default:nobody 2>&1 | grep -o -i 'forbidden' | head -1)"

step "4. An app's own metrics"
scrape() { k exec scraper -- sh -c "wget -q -O- http://$AIP:9100/metrics" 2>/dev/null; }
AIP=$(k get pod app-metrics -o jsonpath='{.status.podIP}')
S1=$(scrape); T1=$(date +%s); sleep 5; for _ in 1 2 3; do scrape >/dev/null; done; S2=$(scrape); T2=$(date +%s)
rec app_metric_types "$(echo "$S2" | awk '/^# TYPE/{print $3":"$4}' | paste -sd,)"
V1=$(echo "$S1" | awk '/^lab_scrapes_total /{print $2}'); V2=$(echo "$S2" | awk '/^lab_scrapes_total /{print $2}')
rec app_counter_delta "$((V2 - V1))"

step "5. The Metrics API"
rec top_before "$(k top pod busy 2>&1 | grep -o -i 'Metrics API not available' | head -1)"
k apply -f "$K8S/metrics-server-v0.9.1.yaml" >/dev/null
k -n kube-system patch deploy metrics-server --patch-file "$K8S/metrics-server-kind-patch.yaml" >/dev/null
k -n kube-system rollout status deploy/metrics-server --timeout=180s >/dev/null
for _ in $(seq 90); do k top pod busy >/dev/null 2>&1 && break; sleep 2; done
rec apiservice_available "$(k get apiservice v1beta1.metrics.k8s.io -o jsonpath='{.status.conditions[?(@.type=="Available")].status}')"
MC=$(k top pod busy --no-headers | awk '{print $2}' | tr -d m)
rec top_cpu_nonzero "$( [ "${MC:-0}" -gt 0 ] 2>/dev/null && echo yes || echo "no: $MC")"
rec metrics_api_kinds "$(k get --raw /apis/metrics.k8s.io/v1beta1 | jq -r '[.resources[].kind] | unique | join(",")')"

echo; echo "results in $OUT"
