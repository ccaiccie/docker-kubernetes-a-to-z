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
check ds_default "2/2 on batch-worker,batch-worker2" "a DaemonSet runs one pod per worker"
check ds_tolerating "3/3 on batch-control-plane,batch-worker,batch-worker2" "...and on the control plane when it tolerates the taint"
check control_plane_taint "node-role.kubernetes.io/control-plane:NoSchedule" "the control-plane taint"
check agent_log "agent running on batch-worker…" "each pod knows its node"
check ds_ssd_before 0/0 "nodeSelector disk=ssd: no pods while no node matches"
check ds_ssd_after_label "1/1 on batch-worker2" "label a node: a pod appears there"
check ds_ssd_after_unlabel "0/0 pods=0" "remove the label: the pod goes"
check ds_self_heals 2/2 "deleted DaemonSet pods come back"
check ds_update_strategy "RollingUpdate maxUnavailable=1" "DaemonSets update with RollingUpdate, maxUnavailable 1"
check parallel_succeeded 5 "completions 5: 5 succeeded"
check parallel_max_running 2 "parallelism 2: never more than 2 running"
check parallel_pods 5 "5 pods, one per completion"
check fails_condition "Failed/BackoffLimitExceeded" "a failing Job stops at the backoff limit"
check fails_pods 3 "...after 1 try + 2 retries"
check fails_log "cannot reach the database" "...and its pods' logs explain why"
check slow_condition "Failed/DeadlineExceeded" "activeDeadlineSeconds stops a slow Job"
check slow_pods_left 0 "...and its pod"
check indexed_outputs "processing shard 0 of 4|processing shard 1 of 4|processing shard 2 of 4|processing shard 3 of 4" "an Indexed Job gives each pod its own index"
check indexed_completed 0-3 "...completedIndexes 0-3"
check ttl_job_gone deleted "ttlSecondsAfterFinished deletes the finished Job"
check ttl_pods_gone 0 "...and its pods"
check manual_run_log "report generated at <time>" "create job --from=cronjob runs it now"
check manual_run_owner manual "...marked as a manual run"
check scheduled_within_s_le_75 yes "the schedule created a Job within a minute"
check last_schedule_second 00 "...exactly on the minute"
check scheduled_job_name "report-<minutes>" "scheduled Jobs are named after the CronJob plus a time value"
check scheduled_job_owner CronJob/report "...and owned by the CronJob"
check suspended_new_jobs 0 "suspend: true stops new runs"
check cron_fields "schedule=* * * * * concurrency=Forbid keep=2/1" "schedule, concurrencyPolicy and history limits"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
