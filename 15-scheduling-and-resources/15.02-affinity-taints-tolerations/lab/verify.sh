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
check zones 'sched-worker=zone-a,sched-worker2=zone-a,sched-worker3=zone-b' 'three workers: two in zone-a, one in zone-b'
check control_plane_taint node-role.kubernetes.io/control-plane:NoSchedule 'control plane tainted NoSchedule'
check plain_on_control_plane 0 '...so no ordinary pods land there'
check plain_nodes 'sched-worker,sched-worker2,sched-worker3' '...they use all three workers'
check ssd_pod_node sched-worker 'nodeSelector disktype=ssd: the SSD node'
check nvme_pod_event "didn't match Pod's node affinity/selector" 'nodeSelector disktype=nvme: no match'
check nvme_pod_phase Pending '...Pending'
check zone_a_nodes 'sched-worker,sched-worker2' 'required affinity zone-a: only zone-a nodes'
check prefer_ssd_node sched-worker 'preferred ssd: lands on the SSD node'
check prefer_nvme_phase Running 'preferred nvme: no match, runs anyway'
check ignored_during_execution 'pods keep running on sched-worker2 (now zone-b)' 'relabel a node: running pods stay (IgnoredDuringExecution)'
check zone_a_running_after_relabel 4 '...all 4 still running'
check web_nodes 'sched-worker,sched-worker2,sched-worker3' 'anti-affinity: one web pod per node'
check web_4th_replica Pending '4th replica: Pending'
check web_4th_event "didn't match pod anti-affinity rules" '...anti-affinity rules'
check web_running 3 '...3 running'
check cache_with_ssd_pod 'same node (sched-worker)' 'pod affinity: cache next to ssd-pod'
check plain_on_tainted 0 'NoSchedule taint: no plain pods on sched-worker3'
check plain_nodes_tainted 'sched-worker,sched-worker2' '...only the other two workers'
check gpu_job_node sched-worker3 'toleration + nodeSelector: lands on the tainted node'
between victim_gone_seconds 0 10 'NoExecute: pod without toleration evicted at once'
check patient_after_5s Running 'tolerationSeconds 20: still there after 5 s'
between patient_gone_seconds 18 40 '...evicted after about 20 s'
check stayer_after Running 'toleration without seconds: stays'
check spread_6 'zone-a=3 zone-b=3' 'spread maxSkew 1 by zone: 3 and 3'
check spread_8_zone_b_cordoned 'running=7 pending=1' 'zone-b cordoned, 8 replicas: 7 run, 1 waits'
check spread_pending_event "didn't match pod topology spread constraints" '...topology spread constraints'
check spread_8_after_uncordon 'zone-a=4 zone-b=4' 'uncordon: 4 and 4'
check spread_9_skew 1 '9 replicas: skew 1'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
