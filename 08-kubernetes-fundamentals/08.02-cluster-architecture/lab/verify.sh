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
has() { if v "$1" | grep -q -- "$2"; then ok "$3"; else no "$3" "$(v "$1")"; fi; }
lt() { if awk -v a="$(v "$1")" -v b="$2" 'BEGIN{exit !(a!="" && a<b)}'; then ok "$3 ($(v "$1") s)"; else no "$3" "$(v "$1")"; fi; }
check node_containers "arch-control-plane,arch-worker" "each node is a Docker container"
for c in etcd kube-apiserver kube-controller-manager kube-scheduler kube-proxy; do has cp_containers "$c" "the control-plane node runs $c"; done
has worker_containers kube-proxy "the worker runs kube-proxy"
has runtime containerd "the container runtime is containerd"
check static_manifests "etcd.yaml,kube-apiserver.yaml,kube-controller-manager.yaml,kube-scheduler.yaml" "four static pod manifests"
check kubelet_cp active "the kubelet runs on the control plane as a service"
check kubelet_worker active "...and on the worker"
check kubelet_is_container 0 "the kubelet itself is not a container"
check api_version v1.37.0 "the API server reports its version"
check api_readyz ok "/readyz says ok"
has kubectl_request 'verb="GET" url="https://127.0.0.1:<port>/api/v1/namespaces/default/pods' "kubectl is an HTTPS client of the API"
has kubectl_request 'status="200 OK"' "...and the request returned 200 OK"
check etcd_deployment_key 1 "etcd has a key for the Deployment"
check etcd_pod_keys 2 "...and one key per pod"
[ "$(v etcd_total_keys)" -gt 100 ] 2>/dev/null && ok "etcd holds $(v etcd_total_keys) keys" || no "etcd keys" "$(v etcd_total_keys)"
has etcd_value_is_protobuf '^k8s' "values start with the Kubernetes protobuf prefix k8s"
check scheduled_events 2 "the scheduler assigned both pods"
check scheduler_running 0 "the scheduler was stopped"
check pending_without_scheduler 2 "new pods stay Pending without it"
check pending_node_name "" "...with no node assigned"
lt scheduled_after_restore_s 120 "they're scheduled once it's back"
check running_after_scheduler_back 4 "all 4 run"
check controller_manager_running 0 "the controller manager was stopped"
check pods_10s_after_delete_without_cm 1 "a deleted pod is not replaced without it"
check deployment_desired 2 "...although 2 are desired"
lt replaced_after_cm_back_s 120 "it's replaced once the controller manager is back"
check pods_after_cm_back 2 "back to 2"
[ -n "$(v proxy_mode)" ] && ok "kube-proxy mode: $(v proxy_mode)" || no "proxy mode" ""
[ "$(v service_rules_on_worker)" -ge 1 ] 2>/dev/null && ok "the worker has $(v service_rules_on_worker) rules for the Service" || no "rules" "$(v service_rules_on_worker)"
check service_answers 200 "the Service answers from the node"
check node_status_without_kubelet Unknown "without its kubelet the node becomes Unknown"
check containers_still_running 2 "...but both web containers keep running"
check pod_still_serves 200 "...and still serve"
check node_after_kubelet_back True "the node is Ready again with its kubelet"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
