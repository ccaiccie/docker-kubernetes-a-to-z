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
P1=${PP_PORT:-8110}; P2=$((P1+1))
check docker_port "80/tcp -> 127.0.0.1:$P1|80/tcp -> 127.0.0.1:<random>|80/udp -> 127.0.0.1:$P2" "three publish forms: fixed, random, udp"
check random_port_range ephemeral "a host port left empty gets an ephemeral port"
check curl_fixed 200 "the fixed port answers"
check curl_random 200 "the random port answers"
check listening_only_loopback "127.0.0.1:$P1" "the port listens on 127.0.0.1 only"
check dnat_rules 3 "one DNAT rule per published port"
v dnat_example | grep -q -- "-d 127.0.0.1/32 .*--dport $P1 -j DNAT --to-destination" && ok "the DNAT rule matches 127.0.0.1:$P1" || no "dnat example" "$(v dnat_example)"
check filter_accept 2 "filter rules accept tcp and udp to port 80"
check prerouting_to_docker 1 "nat PREROUTING jumps to DOCKER"
v forward_jumps | grep -q '^DOCKER-USER,DOCKER-FORWARD' && ok "FORWARD checks DOCKER-USER before DOCKER-FORWARD" || no "forward order" "$(v forward_jumps)"
check docker_user_exists yes "the DOCKER-USER chain exists for your own rules"
check proxy_processes 1 "a docker-proxy process listens for the port"
check client_ip_seen "$(v bridge_gateway)" "via docker-proxy, nginx sees the bridge gateway as the client"
check other_network_to_web "timed out" "another network can't reach an unpublished port"
check same_network_to_web "Welcome to nginx!" "the same network can reach it without publishing"
check duplicate_publish_error "port is already allocated" "a host port can be published only once"
check dnat_rules_after_stop 0 "stopping removes the NAT rules"
check proxy_after_stop 0 "stopping removes docker-proxy"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
