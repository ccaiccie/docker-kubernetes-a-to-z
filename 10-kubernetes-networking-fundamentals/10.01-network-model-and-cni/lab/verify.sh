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
match() { if v "$1" | grep -qE "$2"; then ok "$3"; else no "$3" "$(v "$1")"; fi; }
# step 1
check cni_pods 3 "kind's CNI (kindnet) runs one pod per node"
check cluster_pod_cidr 10.244.0.0/16 "cluster pod range 10.244.0.0/16"
check service_cidr 10.96.0.0/16 "Service range 10.96.0.0/16, separate from pods"
CIDRS=$(grep '^podcidr_' "$R" | cut -d= -f2 | sort -u)
if [ "$(echo "$CIDRS" | grep -cE '^10\.244\.[0-9]+\.0/24$')" = 3 ]; then ok "each node got its own /24 slice"; else no "each node got its own /24 slice" "$(echo $CIDRS)"; fi
check node_ips_in_docker_kind_network yes "node IPs come from Docker's kind network"
check pod_network_pods 8 "8 pods use the pod network (host network pods excluded)"
check every_pod_ip_in_its_node_podcidr yes "every pod IP is inside its node's podCIDR"
check hostnet_pod_ip_is_node_ip yes "a hostNetwork pod has the node's IP"
check kube_proxy_uses_host_network true "kube-proxy runs with hostNetwork"
# step 2
check same_node_src_seen client-pod-ip "same node: server sees the client pod's own IP"
check cross_node_src_seen client-pod-ip "across nodes: server sees the client pod's own IP (no NAT)"
check node_agent_src_seen node-ip "a node reaches pods directly (with its own IP)"
check ttl_same_node 63 "same node: one routed hop (TTL 63)"
check ttl_cross_node 62 "across nodes: two routed hops (TTL 62)"
# step 3
check duo_same_ip_both_containers yes "two containers in a pod share one IP"
check duo_sidecar_reaches_web_on_localhost yes "...and reach each other on localhost"
check clash_first_ready true "first nginx in clash got port 80"
check clash_second_restarts_ge1 yes "second nginx in clash keeps restarting"
check clash_second_error "bind() to 0.0.0.0:80 failed (98: Address in use)" "...because port 80 is taken in the shared namespace"
# step 4
check cni_conf_files 10-kindnet.conflist "one CNI config in /etc/cni/net.d"
check cni_plugin_chain ptp,portmap "plugin chain: ptp then portmap"
check cni_ipam host-local "IPAM: host-local"
check cni_bins_include host-local,loopback,portmap,ptp "plugin binaries in /opt/cni/bin"
check pod_eth0_peer_on_node "veth<id>" "pod eth0 is one end of a veth pair"
check route_to_pod_on_node "dev veth<id>" "node routes each local pod IP to its veth"
check route_to_worker2_podcidr_via worker2-node-ip "other nodes' pod ranges are routed via their node IP"
match ipam_files_match_pods_on_worker1 '^yes \([0-9]+\)$' "one IPAM reservation file per pod"
# step 5
check cni_version_cmd "lists 1.0.0" "VERSION: ptp supports spec 1.0.0"
check cni_add_ip 10.123.0.2/24 "ADD returned an IP from the configured range"
check cni_add_gateway 10.123.0.1 "...with a gateway"
check netns_eth0_has_ip 1 "eth0 created in the new namespace with that IP"
check ipam_file_for_demo demo1 "host-local recorded the reservation for container demo1"
check node_route_to_demo 1 "node got a route to it via a veth"
check after_del_netns_eth0 0 "DEL removed the interface"
check after_del_ipam_file gone "DEL released the IP"
# step 6
check outside_sees_src node-ip "leaving the cluster: source NAT to the node IP"
check outside_to_pod_ip unreachable "outside the cluster, pod IPs aren't routable"
check masq_rule_present yes "a MASQUERADE rule exists on the node"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
