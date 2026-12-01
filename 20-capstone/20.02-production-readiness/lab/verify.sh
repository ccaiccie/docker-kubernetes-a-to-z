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
check naive_score 1/14 'naive deployment: 1/14'
check ready_score 14/14 'ready deployment: 14/14'
check naive_passes 'image tag is not latest' "naive's only pass"
check ready_spread 2 'ready replicas on 2 nodes'
check ready_runs_as 101 'runs as UID 101'
check ready_prestop 5 'preStop sleep 5 s'
check ready_rootfs_readonly 'Read-only file system' 'root filesystem is read-only'
check psa_rejects_naive_pod 'violates PodSecurity "restricted:latest"' 'Pod Security restricted rejects the naive pod'
check psa_reasons 'allowPrivilegeEscalation != false,runAsNonRoot != true,seccompProfile,unrestricted capabilities' '...naming four reasons'
check naive_pod_during_drain Pending 'drain: the pinned naive pod is Pending'
between naive_failed_during_drain 20 80 '...naive app loses many of 80 requests'
check ready_failed_during_drain 0 'ready app: 0 failed during the drain'
check naive_ready_after_uncordon 1 'naive recovers only after uncordon'
check ready_ready_after_drain 2 'ready back to 2 replicas'
check drain_evicted_ready 1 'drain evicted one ready pod (PDB allowed it)'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
