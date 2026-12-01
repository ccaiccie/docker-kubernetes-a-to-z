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
check class_none BestEffort 'no requests or limits: BestEffort'
check class_requests Burstable 'requests only: Burstable'
check class_limits-only Guaranteed 'limits only: Guaranteed...'
check limits_only_requests '500m 128Mi' '...because the requests were copied from the limits'
check class_equal Guaranteed 'requests == limits: Guaranteed'
check memory_max_none max 'BestEffort: memory.max = max'
check cpu_max_none 'max 100000' 'BestEffort: cpu.max = max'
check cpu_weight_none 1 'BestEffort: cpu.weight 1'
check slice_none kubepods-besteffort.slice '...in the besteffort cgroup slice'
check oom_score_adj_none 1000 '...oom_score_adj 1000'
check memory_max_requests max 'Burstable without limits: memory.max = max'
check cpu_max_requests 'max 100000' '...cpu.max = max'
check cpu_weight_requests 35 '...250m request: cpu.weight 35'
check slice_requests kubepods-burstable.slice '...in the burstable slice'
between oom_score_adj_requests 2 999 '...oom_score_adj between 2 and 999'
check memory_max_equal 134217728 'Guaranteed: memory.max = 128 MiB'
check cpu_max_equal '50000 100000' '...cpu.max = 50 ms per 100 ms (500m)'
check cpu_weight_equal 59 '...500m request: cpu.weight 59'
check slice_equal kubepods.slice '...directly under kubepods'
check oom_score_adj_equal -997 '...oom_score_adj -997'
check hog_restarts_at_least_2 yes 'memory hog restarted repeatedly'
check hog_last_reason OOMKilled '...reason OOMKilled'
check hog_last_exit 137 '...exit code 137'
check hog_state CrashLoopBackOff '...CrashLoopBackOff'
check hog_pod_phase Running '...the pod itself stays (Running phase)'
check limited_cpu_max '20000 100000' '200m limit: cpu.max 20 ms per 100 ms'
check limited_throttled_periods yes '...and was throttled'
check limited_restarts 0 '...never killed'
between_f() { x=$(v "$1"); if awk -v x="$x" -v a="$2" -v b="$3" 'BEGIN{exit !(x>=a && x<=b)}'; then ok "$4"; else no "$4" "$x"; fi; }
between_f limited_cores 0.17 0.21 '...used about 0.20 cores'
between_f free_cores 0.80 1.05 'no limit: a busy loop used about a whole core'
check free_throttled_periods no '...without throttling'
check too_big_phase Pending '1000 CPU request: Pending'
check too_big_reason 'Insufficient cpu' '...Insufficient cpu'
check resize_before '20000 100000 / 67108864' 'resizable: 200m CPU, 64 MiB'
check cpu_resize '40000 100000 restarts=0' 'CPU resized in place, no restart'
check memory_resize '134217728 restarts=1' 'memory resized with a container restart (RestartContainer)'
check status_resources '400m 128Mi' 'status shows the new resources'
check patch_without_subresource Forbidden 'plain pod patch of resources: Forbidden'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
