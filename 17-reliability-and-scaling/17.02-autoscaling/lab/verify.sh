#!/usr/bin/env bash
# Checks results.txt from ./lab.sh. Exit code 0 only if every check passes.
cd "$(dirname "$0")"
R=results.txt
[ -f "$R" ] || { echo "run ./lab.sh first"; exit 1; }
pass=0; fail=0
v() { grep -m1 "^$1=" "$R" | cut -d= -f2-; }
ok() { echo "PASS  $1"; pass=$((pass+1)); }
no() { echo "FAIL  $1 (got '$2')"; fail=$((fail+1)); }
check() { if [ "$(v "$1")" = "$2" ]; then ok "$3"; else no "$3" "$(v "$1")"; fi; }
between() { x=$(v "$1"); if [ "$x" -ge "$2" ] 2>/dev/null && [ "$x" -le "$3" ]; then ok "$4"; else no "$4" "$x"; fi; }
check top_before 'Metrics API not available' 'no metrics-server: kubectl top fails'
between metrics_seconds 1 300 'metrics-server installed and serving'
check apiservice True '...APIService v1beta1.metrics.k8s.io Available'
check top_nodes '2 nodes' '...kubectl top nodes works'
check raw_api NodeMetricsList '...the Metrics API answers directly'
check idle_utilization_below_target yes 'idle: utilization below the 50% target'
check idle_replicas 1 '...1 replica'
check hpa_able True '...HPA AbleToScale'
between scale_up_seconds 1 300 'load: scaled up to 3+'
check max_replicas_at_least_3 yes '...at least 3 replicas'
check max_replicas_within_limit yes '...never above maxReplicas 6'
check scale_up_event 'SuccessfulRescale: New size: N; reason: cpu resource utilization (percentage of request) above target' '...event: above target'
between scale_down_seconds 1 600 'load stopped: back down'
check replicas_after 1 '...to 1 replica'
check scale_down_event 'SuccessfulRescale: New size: 1; reason: All metrics below target' '...event: all metrics below target'
check bare_event 'FailedGetResourceMetric: failed to get cpu utilization: missing request for cpu in container web of Pod bare-...' 'no CPU request: HPA cannot compute utilization'
check bare_scaling_active False '...ScalingActive False'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
