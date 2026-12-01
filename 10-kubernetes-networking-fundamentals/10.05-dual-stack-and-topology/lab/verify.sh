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
# 1
check node_zones "ds-control-plane=none,ds-worker=zone-a,ds-worker2=zone-b" "workers labelled zone-a and zone-b"
check node_internal_ip_families IPv4,IPv6 "node InternalIPs: IPv4 and IPv6"
check node_podcidrs_families IPv4,IPv6 "node podCIDRs: IPv4 and IPv6"
check node_podcidr_v6_prefix /64 "IPv6 podCIDR per node is a /64"
check service_cidrs "10.96.0.0/16,fd00:10:96::/112" "two Service ranges"
check cluster_cidrs "10.244.0.0/16,fd00:10:244::/56" "two pod ranges"
check pod_ips_families IPv4,IPv6 "pods get an IPv4 and an IPv6 address"
check pod_ip_field_family IPv4 "status.podIP holds the first (IPv4)"
check pod_eth0_has_global_v6 1 "eth0 has a global IPv6 address"
# 2
check web_default "policy=SingleStack families=IPv4 clusterIPs=IPv4 clusterIP=IPv4" "nothing set: SingleStack IPv4"
check web_dual "policy=PreferDualStack families=IPv4,IPv6 clusterIPs=IPv4,IPv6 clusterIP=IPv4" "PreferDualStack: two cluster IPs, IPv4 first"
check web_dual_v6first "policy=PreferDualStack families=IPv6,IPv4 clusterIPs=IPv6,IPv4 clusterIP=IPv6" "ipFamilies [IPv6, IPv4]: clusterIP is IPv6"
check web_v6only "policy=SingleStack families=IPv6 clusterIPs=IPv6 clusterIP=IPv6" "SingleStack IPv6"
check change_primary_family "is invalid expected an IPv6 value as indicated by \`ipFamilies[0]\`" "the primary family can't be changed"
check drop_secondary_family "allowed: clusterIPs=IPv4" "the secondary family can be removed"
check web_dual_slices IPv4,IPv6 "dual-stack Service: one EndpointSlice per family"
check web_default_slices IPv4 "single-stack: IPv4 slices only"
check web_dual_rules_v4_v6 "14 14" "kube-proxy: 14 rules in iptables and 14 in ip6tables"
check web_dual_v6_dnat_targets_are_v6 4 "ip6tables DNAT to the 4 pods' IPv6 addresses"
# 3
check http_v4_cluster_ip 1 "HTTP over the IPv4 cluster IP"
check http_v6_cluster_ip 1 "HTTP over the IPv6 cluster IP"
check http_v6_pod_direct 1 "pod to pod over IPv6"
check v6_server_sees_client_v6 yes "server logs the client's IPv6 address"
check v6_seen_source_kind client "...the client pod's own IPv6 address"
check dns_web_dual "A=IPv4 AAAA=IPv6" "dual-stack Service: A and AAAA"
check dns_web_default "A=IPv4 AAAA=none" "IPv4-only Service: no AAAA"
check dns_web_v6only "A=none AAAA=IPv6" "IPv6-only Service: no A"
check dns_dual_aaaa_is_v6_cluster_ip yes "AAAA = the IPv6 cluster IP"
# 4
check solo_zone zone-a "solo runs in zone-a (worker 1)"
check solo_local_from_same_node 1 "internalTrafficPolicy Local: works from solo's node"
check solo_local_from_other_node "timed out" "...times out from another node"
check solo_local_rule_on_other_node "-j DROP" "...because that node DROPs it (no local endpoints)"
check solo_cluster_from_other_node 1 "the Cluster policy works from anywhere"
# 5
check web_zone_hints "zone-a->zone-a,zone-a->zone-a,zone-b->zone-b,zone-b->zone-b" "PreferSameZone: each endpoint hinted for its own zone"
check web_node_hints_for_nodes 4 "PreferSameNode: each endpoint hinted for its own node"
check web_zone_pods_per_zone "zone-a=2 zone-b=2" "web: 2 pods per zone"
check default_from_a_pods 4 "default Service from zone-a: all 4 pods"
check default_from_a_zones "zone-a,zone-b" "...in both zones"
check zone_from_a_pods 2 "PreferSameZone from zone-a: 2 pods"
check zone_from_a_zones zone-a "...only zone-a"
check zone_from_b_zones zone-b "PreferSameZone from zone-b: only zone-b"
check node_from_a_zones zone-a "PreferSameNode from worker 1: only its node's pods"
check solo_zone_hint zone-a "solo-zone: hint zone-a"
check solo_zone_from_b 1 "no endpoints in zone-b: falls back cluster-wide"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
