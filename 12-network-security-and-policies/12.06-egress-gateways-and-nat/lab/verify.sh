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
check ext_outside_cluster yes "the partner server is outside the pod network"
check ext_sees_this_host yes "...and reachable from this host"
check direct_client_1 egw1-worker "client-1 direct: the partner sees egw1-worker's IP"
check direct_client_2 egw1-worker2 "client-2 direct: the partner sees egw1-worker2's IP"
check pod_ip_hidden yes "the pod IP never reaches the partner (SNAT)"
check masquerade_rule present "a masquerade rule exists on the node"
check via_proxy_client_1 egw1-worker "client-1 via the proxy: egw1-worker"
check via_proxy_client_2 egw1-worker "client-2 via the proxy: also egw1-worker"
check locked_direct_client_2 blocked "policies applied: direct egress blocked"
check locked_via_proxy_client_2 egw1-worker "...the proxy still works"
check locked_other_dest blocked "...other destinations blocked"
check moved_via_proxy_client_1 egw1-worker2 "proxy moved: the source IP moves with it"
check proxy_node_now egw1-worker2 "...proxy now on egw1-worker2"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
