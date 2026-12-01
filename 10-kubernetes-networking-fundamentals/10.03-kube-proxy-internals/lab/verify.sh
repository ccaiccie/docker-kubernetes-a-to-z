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
# iptables mode
check ipt_kube_proxy_pods 3 "kube-proxy runs on all 3 nodes (DaemonSet)"
check ipt_proxier_log "Using iptables Proxier" "kube-proxy log: iptables mode"
check ipt_services_rule_for_cluster_ip "jump to KUBE-SVC-…" "KUBE-SERVICES matches the cluster IP and jumps to the Service chain"
check ipt_svc_chain_endpoint_jumps 3 "Service chain: one jump per endpoint"
check ipt_probabilities "0.33333333349,0.50000000000" "probabilities 1/3, then 1/2, then the rest"
check ipt_dnat_targets_are_pod_ips_8080 yes "endpoint chains DNAT to podIP:8080"
check ipt_same_rules_on_every_node yes "same rules on every node"
check ipt_client_ip_preserved yes "client pod IP preserved through the cluster IP"
check ipt_spread_60_requests_distinct_pods 3 "60 requests reached all 3 pods"
check ipt_web_nat_rules_3_endpoints 11 "11 nat rules for the Service at 3 endpoints"
check ipt_web_nat_rules_20_endpoints 62 "62 at 20 endpoints"
check ipt_rules_per_extra_endpoint 3.0 "3 more rules per extra endpoint"
check ipt_first_probability_20 0.04999999981 "first probability 1/20"
check ipt_no_endpoints_reject_rule 1 "no endpoints: a REJECT rule in the filter table"
check ipt_no_endpoints_svc_chain 0 "...and no endpoint jumps"
check ipt_no_endpoints_request "connection refused" "...so clients get connection refused"
check ipt_affinity_60_requests_distinct_pods 1 "ClientIP affinity: 60 requests, 1 pod"
check ipt_affinity_timeout_rule 10800 "affinity rule: recent --rcheck --seconds 10800"
check ipt_affinity_default_timeout 10800 "default timeoutSeconds 10800 (3 hours)"
check ipt_nodeport_on_node_ip 1 "NodePort on the node IP"
check ipt_nodeport_on_localhost 1 "iptables mode: NodePort also on 127.0.0.1"
# nftables mode
check nft_proxier_log "Using nftables Proxier" "kube-proxy log: nftables mode"
check nft_table_ip_kube_proxy present "nftables table ip kube-proxy"
check nft_iptables_svc_chains 0 "no KUBE-SVC iptables chains"
check nft_service_ips_map_has_cluster_ip 1 "service-ips map: cluster IP . tcp . 80"
check nft_service_chain "service-…-default/web/tcp/http" "one chain per Service port"
check nft_service_chain_rules_3_endpoints 1 "a single rule at 3 endpoints"
check nft_random_selection "numgen random mod 3" "...numgen random mod 3"
check nft_dnat_map_is_pod_ips_8080 yes "...mapping to podIP . 8080"
check nft_endpoint_chains 0 "no per-endpoint chains (no affinity)"
check nft_client_ip_preserved yes "client pod IP preserved"
check nft_spread_60_requests_distinct_pods 3 "60 requests reached all 3 pods"
check nft_affinity_60_requests_distinct_pods 1 "ClientIP affinity: 1 pod"
check nft_affinity_sets 3 "one affinity set per endpoint"
check nft_nodeport_on_node_ip 1 "NodePort on the node's primary IP"
check nft_nodeport_on_localhost 0 "nftables mode: not on 127.0.0.1 by default"
check nft_service_chain_rules_20_endpoints 1 "still a single rule at 20 endpoints"
check nft_random_selection_20 "numgen random mod 20" "...numgen random mod 20"
check nft_no_endpoints_map_entry "goto reject-chain" "no endpoints: no-endpoint-services → reject-chain"
check nft_no_endpoints_request "connection refused" "...connection refused"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
