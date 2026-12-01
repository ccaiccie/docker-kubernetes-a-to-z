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
between first_sync_seconds 0 15 'first commit reaches the cluster within one or two intervals'
check objects_in_cluster feature-flags,web,web '...ConfigMap, Deployment and Service'
between commit_to_cluster_seconds 0 15 'a commit (replicas 3) applied within seconds'
check ready_after_commit 3 '...3 ready'
check drift_seen_by_diff exit=1 'manual scale: kubectl diff -k sees drift'
between self_heal_seconds 0 15 '...the reconciler heals it'
check diff_after_heal exit=0 '...diff clean again'
between prune_seconds 0 15 'file deleted from git: object pruned'
check configmap_after_prune 0 '...ConfigMap gone'
between revert_seconds 0 15 'git revert: ConfigMap back'
check git_log_count 4 'history: 4 commits'
check last_commit 'Revert "remove feature flags"' '...the revert is a commit'
check drift_without_reconciler 1 'reconciler stopped: drift stays'
between sync_lines 5 100 'reconciler logged its syncs'
check sync_errors 0 '...with no errors'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
