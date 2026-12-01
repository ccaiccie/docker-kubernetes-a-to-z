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
check exits1_status CrashLoopBackOff 'exit 1: CrashLoopBackOff'
check exits1_last 'Error exit=1' '...last state Error, exit 1'
check exits1_previous 'error: connection refused' '...--previous shows why'
check exits1_backoff_msg 'back-off N restarting failed container' '...waiting message: back-off'
check nocmd_last 'StartError exit=128' 'missing executable: StartError, exit 128'
check nocmd_message 'exec: "/app/server": stat /app/server: no such file or directory' '...message names the path'
check oom_last 'OOMKilled exit=137' 'memory limit exceeded: OOMKilled, exit 137'
check secret_status CreateContainerConfigError 'missing Secret: CreateContainerConfigError'
check secret_message 'secret "db-credentials" not found' '...secret "db-credentials" not found'
check registry_event 'lookup registry.invalid' 'unknown registry: DNS lookup fails'
check registry_status ImagePullBackOff '...ImagePullBackOff'
check too_big 'Insufficient cpu' 'Pending: Insufficient cpu'
check wrong_node "didn't match Pod's node affinity/selector" "Pending: node selector matches nothing"
check no_volume 'persistentvolumeclaim "does-not-exist" not found' 'Pending: missing PVC'
check untolerated 'untolerated taint(s)' 'Pending: untolerated taint'
check pending_phases 'Pending Pending Pending Pending' '...all four Pending'
check untolerated_after_untaint Running 'taint removed: it runs'
check exec_no_shell 'executable file not found in $PATH' 'no shell: kubectl exec fails'
check ephemeral_count 1 'kubectl debug adds one ephemeral container'
check target_process 'PID 1: /pause' '...--target shares the process namespace'
check ephemeral_fs 'target filesystem via /proc/1/root' "...and the target's filesystem"
check restart_count_unchanged 0 '...without restarting the pod'
check copy_phase Running 'debug copy of the crashing pod: Running'
check copy_command 'sleep 3600' '...with the command replaced'
check original_still_crashing 'yes (restarts >= 2)' '...original untouched'
check node_debugger_host_root 1 "node debugger: node's root at /host"
check node_debugger_hostpid 'true true' '...host PID and network namespaces'
check node_debugger_node debug-control-plane '...on the chosen node'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
