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
check web_nodes '3 nodes' 'web: one replica on each of 3 workers'
check pdb_initial 'healthy=3 desired=2 allowed=1' 'PDB minAvailable 2: one disruption allowed'
check drain1 drained 'first drain succeeds'
check replacement '1 pending' '...replacement has nowhere to go (anti-affinity)'
check pdb_after_drain1 'healthy=2 allowed=0' '...PDB: no disruptions left'
check drain2_blocked yes 'second drain blocked'
check drain2_reason "Cannot evict pod as it would violate the pod's disruption budget" '...by the PDB'
check web_running_during 2 '...2 replicas kept running'
check pdb_after_uncordon 'healthy=3 allowed=1' 'uncordon: replacement runs, budget back'
check drain2_retry drained 'second drain now succeeds'
between naive_requests 300 1000 'naive rollout: traffic during the update'
between naive_failures 1 1000 '...requests failed'
between careful_requests 300 1000 'careful rollout: traffic during the update'
check careful_failures 0 '...zero failed requests'
check careful_prestop 5 '...preStop sleep of 5 s'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
