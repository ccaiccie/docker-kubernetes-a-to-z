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
check no_provider_external_ip '<pending>' 'no load balancer implementation: EXTERNAL-IP stays <pending>'
check no_provider_nodeport_allocated yes '...but a NodePort is already allocated'
check no_provider_clusterip_allocated yes '...and a ClusterIP'
between lb_ip_seconds_after_pool 0 30 'MetalLB assigns an IP soon after the pool exists'
check lb_ip_assigned yes 'EXTERNAL-IP assigned'
check lb_ip_in_pool yes '...from the configured pool'
check lb_ip_on_kind_network yes '...on the kind Docker network'
check allocated_by lb1-pool '...recorded in an annotation'
check published_host_ports_0000 0 'no host ports published on 0.0.0.0'
check etp_default Cluster 'externalTrafficPolicy defaults to Cluster'
check cluster_lb_response 'pod=web-*' 'the LoadBalancer IP reaches the pod'
check cluster_client_seen node 'Cluster: the pod sees a node IP, not the client'
check cluster_announcer_known yes 'MetalLB reports which node announces the IP'
check cluster_arp_matches_announcer yes "...and this host's ARP entry points at that node"
check cluster_nodeport_worker2 ok 'Cluster: NodePort works on a node without the pod'
check cluster_hc_nodeport '' 'Cluster: no healthCheckNodePort'
check local_hc_nodeport_allocated yes 'Local: healthCheckNodePort allocated'
check local_hc_worker '200 1' '...node with the pod: 200, 1 local endpoint'
check local_hc_worker2 '503 0' '...node without: 503, 0'
check local_nodeport_worker ok 'Local: NodePort on the pod node works'
check local_nodeport_worker2 failed '...on the other node it does not'
check local_announcer lb1-worker 'Local: the IP is announced from the node with the pod'
check local_lb_ok_of_10 10 '...and 10 of 10 requests succeed'
check local_client_seen 'client (this host)' 'Local: the pod sees the real client IP'
check back_to_cluster_hc '' 'back to Cluster: healthCheckNodePort released'
check deleted_lb_ip_answers no 'Service deleted: the IP stops answering'
check deleted_l2status 0 '...and MetalLB stops announcing it'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
