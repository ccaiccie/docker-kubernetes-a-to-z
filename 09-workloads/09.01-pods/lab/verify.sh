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
has() { if v "$1" | grep -q -E -- "$2"; then ok "$3"; else no "$3" "$(v "$1")"; fi; }
lt() { if awk -v a="$(v "$1")" -v b="$2" 'BEGIN{exit !(a!="" && a<b)}'; then ok "$3 ($(v "$1") s)"; else no "$3" "$(v "$1")"; fi; }
check duo_ready 2/2 "two containers, both ready"
check duo_containers "web writer" "containers web and writer"
check duo_pod_ips 1 "one IP for the whole pod"
check writer_sees_web_on_localhost "written by the writer container" "writer reaches web on localhost and its file is served (shared network + volume)"
check same_hostname yes "both containers share the hostname"
check sandboxes_for_duo 1 "one pod sandbox"
check containers_for_duo 2 "...holding two containers"
has pause_image '^pause:' "the sandbox uses the pause image"
check init_status_waiting Init:1/2 "first init container done, second still running"
check init_phase_waiting Pending "the pod is Pending during init"
check init_states "make-config:terminated,wait-for-db:running" "init containers run one after the other"
check init_app_state PodInitializing "the app container waits"
check waiting_log "waiting for pod-db" "the init container is waiting for the Service"
lt ready_after_service_s 30 "Ready soon after the Service appears"
check app_read_config "greeting=hello from an init container" "the app reads what the init container wrote"
has init_fails_statuses_seen 'Init:Error' "a failing init container shows Init:Error..."
has init_fails_statuses_seen 'Init:CrashLoopBackOff' "...then Init:CrashLoopBackOff"
check init_fails_restarts_ge1 yes "...retried"
check init_fails_app_state PodInitializing "...and the app never starts"
check init_fails_log "required setting missing" "its log explains why"
lt native_job_complete_s 30 "the Job with a native sidecar completes"
check native_job succeeded=1 "...succeeded=1"
check native_pod_phase Succeeded "...pod Succeeded"
check native_sidecar_saw 3 "the sidecar shipped all 3 log lines"
check classic_job "succeeded= active=1" "the Job with a classic sidecar never completes"
check classic_pod "1/2 NotReady" "...its pod is stuck at 1/2"
check classic_main_state terminated "...although main has finished"
has rp_fail-always '^phase=Running restarts=[2-9] exit=3$' "Always: failed container restarted"
has rp_fail-onfailure '^phase=Running restarts=[2-9] exit=3$' "OnFailure: failed container restarted"
check rp_fail-never "phase=Failed restarts=0 exit=3" "Never: pod Failed"
has rp_ok-always '^phase=Running restarts=[2-9] exit=0$' "Always: even a successful exit is restarted"
check rp_ok-onfailure "phase=Succeeded restarts=0 exit=0" "OnFailure: success ends the pod"
check rp_ok-never "phase=Succeeded restarts=0 exit=0" "Never: Succeeded"
has rp_status_column '^fail-always:(Error|CrashLoopBackOff),ok-always:(Completed|CrashLoopBackOff)$' "STATUS shows Error/Completed/CrashLoopBackOff between restarts"
check change_command "Forbidden: pod updates may not change fields other than" "a pod's command can't be changed"
check change_image_allowed yes "...but its image can"
check ephemeral_containers dbg "kubectl debug added an ephemeral container"
[ "$(v debug_sees_nginx)" -ge 1 ] 2>/dev/null && ok "...which sees nginx's processes" || no "debug ps" "$(v debug_sees_nginx)"
check duo_still_ready 2/2 "the pod kept running"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
