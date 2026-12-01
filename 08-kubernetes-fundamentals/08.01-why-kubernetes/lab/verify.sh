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
lt() { if awk -v a="$(v "$1")" -v b="$2" 'BEGIN{exit !(a!="" && a<b)}'; then ok "$3 ($(v "$1") s)"; else no "$3" "$(v "$1")"; fi; }
check hand_answering_before 3 "by hand: three containers answer"
check hand_crashed_exit_code 1 "one crashes (exit 1)"
check hand_running_10s_after_crash 2 "...and 10 s later nothing has replaced it"
check hand_answering_after 2 "...so only two answer"
check nodes "why-control-plane:Ready,why-worker2:Ready,why-worker:Ready" "kind created three Ready nodes"
check replicas_ready 3 "the Deployment has 3 ready replicas"
check distinct_pods_answering_30 3 "the Service spreads requests over all 3 pods"
v pod_nodes | grep -q why-worker= && v pod_nodes | grep -q why-worker2= && ok "pods run on both workers ($(v pod_nodes))" || no "spread" "$(v pod_nodes)"
lt deleted_pod_replaced_s 10 "a deleted pod is replaced within seconds"
check victim_gone yes "...by a new pod"
check crash_last_exit_code 1 "a crashed process exits 1..."
check crashed_container_restarts 1 "...and the kubelet restarts it"
lt crashed_container_back_s 15 "...within seconds"
lt scale_to_6_s 15 "scaling to 6 replicas takes seconds"
check back_to_3 3 "...and back to 3"
check traffic_requests 250 "250 requests during the rolling update"
check traffic_failed 0 "...none failed"
v traffic_versions | grep -q 'v1=' && v traffic_versions | grep -q 'v2=' && ok "...answered by v1, then v2 ($(v traffic_versions))" || no "versions" "$(v traffic_versions)"
check all_pods_v2 12 "afterwards every answer is v2"
[ "$(v pods_on_failed_node_before)" -ge 1 ] && ok "the failed node ran $(v pods_on_failed_node_before) app pods" || no "pods on node" "$(v pods_on_failed_node_before)"
lt node_notready_after_s 120 "Kubernetes noticed the failed node"
lt replaced_on_healthy_nodes_after_s 180 "...and replaced its pods on healthy nodes"
check ready_after_node_failure 3 "3 replicas ready again"
check answers_after_node_failure 12 "the app answers every request"
check node_back Ready "the node rejoins when it comes back"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
