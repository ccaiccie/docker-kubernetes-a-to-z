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
between first_ready_seconds 1 180 'StatefulSet pod Ready'
check server_version 15.13 'PostgreSQL 15.13'
check claim 'Bound standard 1Gi' 'data-pg-0: Bound, class standard, 1Gi'
check password_in_pod_spec 0 'password comes from a Secret, not the pod spec'
check readiness_probe 'pg_isready -U postgres' 'readiness probe: pg_isready'
check dns_name_resolves yes 'stable DNS name pg-0.pg'
check fingerprint_loaded '10000:046261c1ff9229f5c260fc1d28e4ef94' '10,000 rows loaded'
between graceful_restart_seconds 1 120 'deleted pod back and Ready'
check shutdown_request 'received fast shutdown request' 'pod deletion: a fast shutdown'
check shutdown_clean yes '...that completed cleanly'
check same_node_after_delete yes 'new pod on the same node (the volume is there)'
check startup_after_graceful 'database system was shut down at' '...and started without recovery'
check fingerprint_after_graceful same '...same data'
check fingerprint_before_crash '10500 rows' '500 more rows committed'
check crash_restart_count 1 'SIGKILL: container restarted'
check crash_last_exit 137 '...exit code 137'
check crash_startup 'database system was interrupted' '...startup: interrupted'
check crash_recovery 'database system was not properly shut down; automatic recovery in progress' '...automatic recovery'
check crash_redo 'redo starts at ...' '...WAL redo'
check fingerprint_after_crash same '...every committed row survived'
check pvcs_after_scale_up 'data-pg-0,data-pg-1' 'replicas 2: a second claim'
check pg_0_rows 10500 'pg-0 has the data'
check pg_1_orders_table 'relation "orders" does not exist' 'pg-1 is an empty, separate database'
check service_endpoints 2 '...and the Service now points at both'
check pvcs_after_scale_down 2 'scale back to 1: the claim stays'
check pdb_allowed_disruptions 0 'PDB maxUnavailable 0: no disruptions allowed'
check drain_with_pdb refused 'drain refused'
check drain_with_pdb_reason "Cannot evict pod as it would violate the pod's disruption budget" '...by the disruption budget'
check node_cordoned true '...but the node was cordoned'
check pg_still_running Running '...and the database kept running'
check drain_without_pdb succeeded 'PDB removed: drain succeeded'
check pg_after_drain Pending 'recreated pod: Pending'
check pending_reason "didn't match PersistentVolume's node affinity" '...its volume is on the drained node'
check other_worker_free Ready '...although another worker was Ready'
check still_pending_after_10s Pending '...and it waits, it does not move'
between downtime_seconds 1 180 'uncordon: back'
check fingerprint_after_drain same '...same data'
check cronjob_schedule '0 2 * * *' 'backup CronJob at 02:00'
check backup_job '1 succeeded' 'manual run from the CronJob succeeded'
check backup_file /backups/shop-DATE-TIME.sql '...wrote a dated dump'
check backup_claim_reclaim Delete '...to a claim with reclaim Delete'
check backup_on_node 'a worker node, inside the cluster' '...on a node in the same cluster'
check dump_ends_cleanly 1 'off-cluster pg_dump: complete'
check dump_has_copy 1 '...contains the orders data'
check rows_before_disaster 10600 '100 rows written after the backup'
check pvc_after_sts_deleted Bound 'StatefulSet deleted: claim kept'
check pv_after_pvc_deleted gone 'claim deleted: volume gone (Delete)'
check new_db_orders_table 'relation "orders" does not exist' 'new pod: empty database'
between restore_seconds 0 120 'restore from the dump'
check fingerprint_after_restore 'same as the backup' '...matches the backup exactly'
check rows_after_restore 10500 '...10,500 rows'
check rows_lost 100 '...the 100 rows after the backup are lost'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
