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
check quota_hard '{"limits.cpu":"2","limits.memory":"2Gi","pods":"6","requests.cpu":"1","requests.memory":"1Gi","services":"2"}' 'quota compute: hard limits as written'
check quota_used_empty 'requests.cpu=0 pods=0' '...nothing used yet'
check bare_pod_without_limitrange Forbidden 'pod without resources: Forbidden'
check bare_pod_message 'failed quota: compute: must specify limits.cpu for: app; limits.memory for: app; requests.cpu for: app; requests.memory for: app' '...must specify all four'
check bare_pod_with_limitrange accepted 'with a LimitRange: accepted'
check bare_requests '100m 128Mi' '...defaultRequest applied'
check bare_limits '500m 256Mi' '...default limit applied'
check bare_annotation 'LimitRanger plugin set: cpu, memory request for container app; cpu, memory limit for container app' '...and recorded in an annotation'
check bare_qos Burstable '...so the pod is Burstable'
check quota_used_after_bare 'requests.cpu=100m limits.cpu=500m pods=1' 'quota counts it'
check greedy_pod 'maximum cpu usage per Container is 1, but limit is 2' 'over the LimitRange max: rejected'
check request_only_pod 'must be less than or equal to cpu limit' 'request 700m with default limit 500m: invalid'
check app_ready 3/4 'Deployment of 4: only 3 pods'
check app_event 'exceeded quota: compute, requested: requests.cpu=250m, used: requests.cpu=850m, limited: requests.cpu=1' '...ReplicaSet: exceeded quota'
check app_condition FailedCreate '...Deployment condition ReplicaFailure: FailedCreate'
check quota_used_full 'requests.cpu=850m limits.cpu=1250m pods=4' 'quota usage: 850m requested'
check third_service 'exceeded quota: compute, requested: services=1, used: services=2, limited: services=2' 'object count: third Service rejected'
check pods_running_after_lowering 4 'quota lowered to 2 pods: 4 keep running'
check quota_pods_used_hard 4/2 '...used 4 of 2'
check pods_after_scale_down 3 'scale app to 2: 3 pods'
check extra_pod 'exceeded quota: compute, requested: pods=1, used: pods=3, limited: pods=2' '...new pods rejected until under the limit'
check quota_enforced_within_60s yes 'new scoped quota enforced (server-side dry run refused)'
check vip_pod 'exceeded quota: no-high-priority, requested: pods=1, used: pods=0, limited: pods=0' 'PriorityClass-scoped quota: high-priority pod rejected'
check priority_class_created 100000 '...the PriorityClass itself exists'
check normal_pod_in_team_b accepted '...a pod without the class is accepted'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
