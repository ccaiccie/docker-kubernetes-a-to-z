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
has default_traffic 'failed=0 v1=[0-9]+,v2=[0-9]+$' "default rolling update: no failed requests, v1 then v2"
check default_bounds "max_pods=5 min_available=3" "25%/25% of 4: at most 5 pods, at least 3 available"
check rs_after_first_update "2 replicasets, old one at 0" "a new ReplicaSet; the old one kept at 0"
has surge_traffic 'failed=0 ' "maxSurge 1, maxUnavailable 0: no failures"
check surge_bounds "max_pods=5 min_available=4" "...never below 4 available"
has unavail_traffic 'failed=0 ' "maxSurge 0, maxUnavailable 1: no failures"
check unavail_bounds "max_pods=4 min_available=3" "...never more than 4 pods"
check history_revisions 4 "rollout history lists 4 revisions"
check history_causes "v1: first release|v2: new feature|v2: surge-only restart|v2: unavailable-only restart" "...with their change-cause"
check broken_rollout_status_exit 1 "rollout status fails for the broken release"
check broken_rollout_message "exceeded its progress deadline" "...because it exceeded its progress deadline"
awk -v a="$(v broken_detected_after_s)" 'BEGIN{exit !(a>=25 && a<90)}' && ok "detected after ~progressDeadlineSeconds ($(v broken_detected_after_s) s)" || no "deadline" "$(v broken_detected_after_s)"
check broken_condition "False/ProgressDeadlineExceeded" "Progressing=False, reason ProgressDeadlineExceeded"
check broken_pods "0/1x1,1/1x4" "one unready new pod, four old pods still ready"
has broken_traffic '^requests=450 failed=0 v2=450$' "users only ever saw v2: no failures"
has undo_traffic 'failed=0 ' "rollout undo: no failures"
check after_undo_image roll-app:v2 "undo went back to v2"
check after_undo_revision 6 "...as a new revision number (6)"
has undo1_traffic 'failed=0 v1=[0-9]+' "undo --to-revision=1: no failures, v1 served"
check after_undo1_image roll-app:v1 "...back on v1"
check rs_count_after_rollbacks 5 "old ReplicaSets were reused, not duplicated (5 in total)"
check paused_new_rs 0 "paused: two changes made, no new ReplicaSet"
check paused_pods_image roll-app:v1 "...pods unchanged"
check resumed_new_rs 1 "resumed: exactly one new ReplicaSet"
check resumed_pods "roll-app:v2 GREETING=hello" "...with both changes"
has recreate_traffic 'failed=[1-9][0-9]* ' "Recreate: requests failed during the switch"
has recreate_bounds 'min_available=0$' "...because availability dropped to 0"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
