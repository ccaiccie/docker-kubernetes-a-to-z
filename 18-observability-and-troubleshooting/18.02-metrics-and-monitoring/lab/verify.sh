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
check api_metric_families 'over 100' 'API server exposes over 100 metric families'
check api_request_total_type counter 'apiserver_request_total is a counter'
check api_request_total_stability '[STABLE]' '...marked STABLE'
check api_request_total_labels code,component,dry_run,group,resource,scope,subresource,verb,version '...with these labels'
between counter_delta_after_50_lists 50 55 '50 list requests raise the counter by about 50'
check hist_type histogram 'apiserver_request_duration_seconds is a histogram'
between hist_buckets 10 40 '...with many le buckets'
check hist_inf_equals_count yes '...+Inf bucket equals the count'
check gauge_type gauge 'process_resident_memory_bytes is a gauge'
check kubelet_running_pods_matches yes 'kubelet_running_pods matches the API'
check cadvisor_cpu_counter_grows yes 'cAdvisor CPU counter grows for the busy pod'
check probe_metric 'probe_type="Readiness" result="successful"' 'prober_probe_total counts successful readiness probes'
check nobody_can_read no 'a plain ServiceAccount may not get /metrics'
check prometheus_can_read yes '...one bound to a /metrics ClusterRole may'
check nobody_raw Forbidden '...the raw request is Forbidden'
check app_metric_types lab_scrapes_total:counter,lab_queue_depth:gauge "the app exposes a counter and a gauge"
between app_counter_delta 3 6 '...its counter rises with each scrape'
check top_before 'Metrics API not available' 'kubectl top before metrics-server: not available'
check apiservice_available True 'v1beta1.metrics.k8s.io Available after installing it'
check top_cpu_nonzero yes 'kubectl top shows CPU use'
check metrics_api_kinds NodeMetrics,PodMetrics 'Metrics API offers NodeMetrics and PodMetrics'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
