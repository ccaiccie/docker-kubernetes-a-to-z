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
ge() { if [ "$(v "$1")" -ge "$2" ] 2>/dev/null; then ok "$3"; else no "$3" "$(v "$1")"; fi; }
# step 1
check svc_type ClusterIP "type defaults to ClusterIP"
check cluster_ip_in_service_range "yes (10.96.0.0/16)" "cluster IP comes from the Service range"
check svc_port_to_target "80->http" "port 80 maps to the named targetPort http"
check slices 1 "one EndpointSlice for 3 endpoints"
check slice_managed_by endpointslice-controller.k8s.io "managed by the EndpointSlice controller"
check slice_port http/8080 "slice carries the pods' real port, 8080"
check slice_ready_endpoints 3 "3 ready endpoints"
check slice_ips_are_pod_ips yes "endpoint addresses are the pod IPs"
check cluster_ip_on_any_node_interface 0 "cluster IP is on no node interface (virtual)"
# step 2
check backends_hit 3 "300 requests reached all 3 pods"
ge min_share_pct 20 "...each pod got at least 20%"
check ping_cluster_ip no-reply "the cluster IP doesn't answer ping"
check cluster_ip_after_restart unchanged "cluster IP unchanged after replacing every pod"
check pod_ips_after_restart "all new" "...while every pod IP changed"
check slice_follows_new_pods yes "...and the slice followed the new pods"
# step 3
check unready_pod_condition "ready=false,serving=false,terminating=false" "unready pod: ready=false in the slice"
check unready_pod_still_listed 1 "...still listed"
check unready_pod_running Running "...still Running"
check hits_on_unready_pod 0 "...and got 0 of 150 requests"
check restored_pod_ready true "ready again once /healthz returned"
check endpoints_at_5_replicas 5 "scale to 5: 5 endpoints"
check endpoints_at_0_replicas 0 "scale to 0: no endpoints"
check request_with_no_endpoints "connection refused" "no endpoints: connection refused"
# step 4
check early_pod_has_web_vars 0 "pod created before the Service: no WEB_ variables"
check client_WEB_SERVICE_HOST cluster-ip "pod created after: WEB_SERVICE_HOST = cluster IP"
check client_WEB_SERVICE_PORT 80 "WEB_SERVICE_PORT = 80"
check client_WEB_PORT "tcp://<cluster-ip>:80" "Docker-links style WEB_PORT"
check dns_web cluster-ip "DNS: web"
check dns_web_default cluster-ip "DNS: web.default"
check dns_web_default_svc_cluster_local cluster-ip "DNS: web.default.svc.cluster.local"
check other_ns_short_name fails "from another namespace, 'web' doesn't resolve"
check other_ns_qualified_name cluster-ip "...but 'web.default' does"
# step 5
check ext_has_selector no "ext has no selector"
check ext_controller_slices 0 "so the controller made no slices"
check ext_our_slice_managed_by staff "our own slice (managed-by: staff)"
check ext_reaches_outside_container yes "ext reaches a container outside the cluster"
check ext_cluster_ip_is_virtual yes "ext still gets a cluster IP"
# step 6
check np_node_port 30080 "NodePort 30080 as requested"
check np_also_has_cluster_ip yes "a NodePort Service also has a cluster IP"
check np_auto_port_in_dynamic_band yes "auto-assigned port from 30086-32767"
check host_127_0_0_1_8192 yes "host 127.0.0.1:8192 → node port 30080"
check nodes_answering_30080 3/3 "every node answers on 30080"
check nodeport_src_seen_by_pod node-address "via NodePort the pod sees a node address, not the client"
check nodeport_duplicate "provided port is already allocated" "a second Service can't take 30080"
check nodeport_out_of_range "provided port is not in the valid range. The range of valid ports is 30000-32767" "8080 is outside the NodePort range"
check cluster_ip_from_outside unreachable "a cluster IP isn't reachable from outside"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
