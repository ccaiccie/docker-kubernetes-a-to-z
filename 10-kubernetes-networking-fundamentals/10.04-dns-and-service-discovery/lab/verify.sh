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
# 1
check dns_service_ip 10.96.0.10 "kube-dns Service at 10.96.0.10"
check coredns_replicas 2 "CoreDNS: 2 ready replicas"
check kube_dns_endpoints 2 "kube-dns has 2 ready endpoints"
check kubelet_cluster_dns 10.96.0.10 "kubelet clusterDNS = kube-dns IP"
check kubelet_cluster_domain cluster.local "kubelet clusterDomain = cluster.local"
check corefile_plugins "errors,health,ready,kubernetes,prometheus,forward,cache,loop,reload,loadbalance" "default Corefile plugins"
check corefile_kubernetes_zones "kubernetes cluster.local in-addr.arpa ip6.arpa" "kubernetes plugin zones"
check corefile_forward "forward . /etc/resolv.conf" "everything else forwarded to the node's resolver"
# 2
check pod_nameserver_is_kube_dns yes "pod nameserver = kube-dns"
check pod_search_cluster_part "default.svc.cluster.local svc.cluster.local cluster.local" "search list starts with the cluster domains"
check pod_options ndots:5 "options ndots:5"
check team_pod_first_search team.svc.cluster.local "a pod in 'team' searches team.svc.cluster.local first"
# 3
check a_service cluster-ip "A: web.default.svc.cluster.local → cluster IP"
check srv_service "port 80 target web.default.svc.cluster.local" "SRV _http._tcp.web: port 80, the Service name"
check a_headless_count 3 "A: headless web-h → 3 addresses"
check a_headless_are_pod_ips yes "...the pod IPs"
check srv_headless_answers 3 "SRV on the headless Service: 3 answers"
check a_pod_dashed pod-ip "A: 10-244-x-y.default.pod.cluster.local → pod IP"
check a_pod_service_scoped pod-ip "A: 10-244-x-y.web.default.svc.cluster.local → pod IP"
check db1_hostname db-1 "hostname field → hostname db-1"
check db1_fqdn db-1.grp.default.svc.cluster.local "hostname + subdomain → FQDN"
check a_db1_fqdn pod-ip "...and DNS serves it (headless Service grp)"
check ptr_cluster_ip web.default.svc.cluster.local "PTR: cluster IP → Service name"
check team_short_name fails "from 'team', 'web' doesn't resolve"
check team_qualified cluster-ip "...'web.default' does"
# 4
check probe5_resolv "search default.svc.cluster.local svc.cluster.local cluster.local|options ndots:5" "probe5: cluster search list, ndots:5"
check q_probe5_web_names "+.default.svc.cluster.local." "web: found on the first search domain"
check q_probe5_web_distinct_lookups 2 "...2 lookups (A + AAAA)"
check q_probe5_web_answer cluster-ip "...answer: cluster IP"
check q_probe5_web_default_names "+.default.svc.cluster.local. +.svc.cluster.local." "web.default: 2 names tried"
check q_probe5_web_default_distinct_lookups 4 "...4 lookups"
check q_probe5_db_example_test_names "+.default.svc.cluster.local. +.svc.cluster.local. +.cluster.local. (as typed)" "db.example.test (2 dots < 5): 3 search names, then as typed"
check q_probe5_db_example_test_distinct_lookups 8 "...8 lookups"
check q_probe5_db_example_test_answer 10.123.0.42 "...answer from the local zone"
check q_probe5_db_example_test_dot_names "(as typed)" "db.example.test. (trailing dot): as typed only"
check q_probe5_db_example_test_dot_distinct_lookups 2 "...2 lookups"
check q_probe1_db_example_test_names "(as typed)" "ndots:1: tried as typed first, found"
check q_probe1_db_example_test_distinct_lookups 2 "...2 lookups"
check q_probe5_nothere_example_test_distinct_lookups 8 "a name that doesn't exist: 8 lookups"
check q_probe5_nothere_example_test_answer none "...and no answer"
# 5
check pol_default_nameserver node-resolver "dnsPolicy Default: the node's resolver"
check pol_hostnet_clusterfirst_nameserver node-resolver "hostNetwork + ClusterFirst falls back to the node's resolver"
check pol_hostnet_withhostnet_nameserver kube-dns "hostNetwork + ClusterFirstWithHostNet: kube-dns"
check pol_hostnet_withhostnet_resolves_web_default yes "...and resolves Services"
check default_policy_field ClusterFirst "default dnsPolicy is ClusterFirst"
# 6
check headless_with_one_unready 2 "one pod unready: headless returns 2"
check headless_unready_ip_listed 0 "...without the unready pod"
check publish_not_ready_count 3 "publishNotReadyAddresses: all 3"
check normal_service_still_one_ip yes "normal Service: still one cluster IP"
check headless_restored 3 "ready again: 3"
# 7
check outage_lookup fails "CoreDNS at 0 replicas: lookups fail"
ge outage_lookup_seconds 2 "...slowly (timeouts), not instantly"
check outage_cluster_ip_still_works 1 "the cluster IP still works"
check outage_by_name fails "but connecting by name fails"
check after_restore_lookup resolves "CoreDNS back: lookups work"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
