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
check live_restarts_before 0 'liveness pod healthy: 0 restarts'
check live_status_after_break 'HTTP/1.1 403' 'index.html deleted: / answers 403'
between live_restart_seconds 1 30 'liveness probe restarts it'
check live_restarts_after 1 '...restart count 1'
check live_index_back restored '...fresh container: index.html back'
check live_event_failed 'Liveness probe failed: HTTP probe failed with statuscode: 403' '...event: probe failed with 403'
check live_event_restart 'Container web failed liveness probe, will be restarted' '...event: will be restarted'
check live_last_reason Completed '...stopped gracefully (Completed)'
check ready_endpoints_start 2 'Service web: 2 ready endpoints'
between unready_seconds 0 20 'ready file removed: endpoint removed quickly'
check ready_endpoints_after_fail 1 '...1 ready endpoint'
check unready_pod_ready_condition False '...pod Ready=False'
check unready_pod_phase Running '...still Running'
check unready_pod_restarts 0 '...not restarted'
check unready_pod_still_serves yes '...and still serves when asked directly'
check unready_event 'Readiness probe failed' '...event: Readiness probe failed'
between ready_again_seconds 0 20 'file restored: back in the Service'
check ready_endpoints_end 2 '...2 ready endpoints'
check rollout_status 'timed out waiting' 'broken release: rollout stalls'
check rollout_new_pods_ready False '...new pod never ready'
check rollout_old_pods_serving 2 '...old pods still serving'
check rollout_pods_total 3 '...2 old + 1 new (maxSurge)'
check after_undo '2 ready, 2 pods' 'rollout undo: back to 2 ready pods'
between with_startup_ready_seconds 18 60 'startup probe: slow starter ready after ~20 s'
check with_startup_restarts 0 '...0 restarts'
check no_startup_restarts_at_least_2 yes 'liveness only: restarted repeatedly'
check no_startup_event 'Liveness probe failed: dial tcp IP:80: connect: connection refused' '...connection refused'
check with_startup_restarts_later 0 'startup-probe pod still 0 restarts 30 s later'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
