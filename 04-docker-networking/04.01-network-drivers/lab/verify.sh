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
check default_networks "bridge:bridge,host:host,none:null" "the three default networks and their drivers"
check none_links lo "none: only the loopback interface"
check none_routes 0 "none: no routes at all"
check host_hostname_same yes "host: same hostname as the host"
check host_link_count_same yes "host: sees exactly the host's interfaces"
check host_publish_warning "Published ports are discarded when using host network mode" "host: -p is ignored with a warning"
check default_ping_ip "1 packets received" "default bridge: ping by IP works"
v default_ping_name | grep -q "bad address" && ok "default bridge: ping by name fails" || no "default bridge name" "$(v default_ping_name)"
v default_resolver_source | grep -q "Based on host file" && ok "default bridge: a copy of the host's DNS settings" || no "default resolver" "$(v default_resolver_source)"
check veth_host_side veth "the container's eth0 is one end of a veth pair"
check veth_master "master docker0" "the host end is attached to docker0"
check user_bridge_name exists "a user-defined network gets its own br- bridge"
check user_resolver 127.0.0.11 "user-defined network: Docker's embedded DNS at 127.0.0.11"
check user_name_lookup yes "container names resolve to their IPs"
check user_wget_by_name "Welcome to nginx!" "reach nginx by container name"
check other_by_name "bad address" "another network can't resolve the name"
check other_by_ip "timed out" "another network can't reach the IP either"
check other_after_connect "Welcome to nginx!" "docker network connect joins a second network"
check other_interfaces "eth0,eth1" "the connected container has two interfaces"
check internal_default_route 0 "--internal: no default route"
check macvlan_macs_differ yes "macvlan: each container has its own MAC"
check macvlan_ping "1 packets received" "macvlan: containers reach each other"
check macvlan_dummy_parent 1 "no parent: Docker created a dummy dm- interface"
check macvlan_host_ping unreachable "the host can't reach the isolated macvlan network"
check ipvlan_macs_same yes "ipvlan: containers share the parent's MAC"
check ipvlan_ping "1 packets received" "ipvlan: containers reach each other"
check overlay_error "This node is not a swarm manager" "overlay requires swarm mode"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
