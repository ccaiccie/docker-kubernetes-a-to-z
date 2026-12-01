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
ge() { [ "$(v "$1")" -ge "$2" ] 2>/dev/null && ok "$3" || no "$3" "$(v "$1")"; }
check resolver 127.0.0.11 "user-defined network: nameserver 127.0.0.11"
check resolver_has_ext_servers 1 "resolv.conf records the upstream servers Docker forwards to"
ge forwarded_external 1 "external names are forwarded and answered"
check by_container_name yes "the container name resolves"
check by_hostname yes "the --hostname resolves too"
check dns_names "[dns-web <short-id> webhost]" "DNSNames: name, short ID and hostname"
check by_name_dot_network yes "name.network resolves"
check reverse_lookup "name = dns-web.dns-net" "reverse lookup returns name.network"
check alias_records 3 "one alias, three A records"
check alias_hits_total 30 "30 requests to the alias all answered"
[ "$(v alias_hits | tr ',' '\n' | grep -c .)" -eq 3 ] && ok "all three backends got requests" || no "three backends" "$(v alias_hits)"
check alias_records_after_stop 2 "a stopped container leaves the alias"
ge stopped_name 1 "a stopped container's name stops resolving"
check alias_records_after_start 3 "and comes back on start"
check alias_on_net2 yes "a network-scoped alias resolves on its network"
ge alias_not_on_net1 1 "...but not on another network"
ge api_not_on_net2 1 "net1's alias doesn't exist on net2"
check add_host_entry "10.99.0.5 legacy-db" "--add-host writes /etc/hosts"
check host_gateway_ip "$(v docker0_ip)" "host-gateway resolves to the host's bridge IP"
ge add_host_not_dns 1 "--add-host entries are not in DNS for others"
check custom_nameserver 127.0.0.11 "with --dns, resolv.conf still points at 127.0.0.11"
check custom_ext_servers "ExtServers: [192.0.2.53]" "...which forwards to the --dns server"
check custom_search corp.example "--dns-search sets the search domain"
check custom_options ndots:2 "--dns-opt sets resolver options"
check custom_still_resolves_containers yes "container names still resolve with custom DNS"
check default_bridge_resolver_is_embedded 0 "the default bridge doesn't use the embedded DNS"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
