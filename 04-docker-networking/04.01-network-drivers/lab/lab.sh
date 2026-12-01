#!/usr/bin/env bash
# Lesson 04.01 lab: Docker network drivers (bridge, host, none, macvlan, ipvlan, overlay).
# Creates networks and containers named nd-*. Publishes no ports. The macvlan and
# ipvlan networks are created WITHOUT a parent interface, so Docker gives them an
# isolated dummy parent: nothing touches your physical network. No swarm is created.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
OUT=$LAB/results.txt
: > "$OUT"
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
ex() { dk exec "$@" 2>&1 || true; }
ipof() { dk inspect -f "{{(index .NetworkSettings.Networks \"$2\").IPAddress}}" "$1"; }

for img in alpine:latest nginx:alpine; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull "$img" && touch "$LAB/.pulled-${img//[:\/]/_}"; fi
done
"$LAB/cleanup.sh" >/dev/null 2>&1 || true
: > "$OUT"

step "1. The three networks every Docker host starts with"
rec default_networks "$(dk network ls --format '{{.Name}}:{{.Driver}}' | grep -E '^(bridge|host|none):' | sort | paste -sd, -)"
rec docker0 "$(ip -o -4 addr show docker0 | awk '{print $4}')"
rec bridge_subnet "$(dk network inspect bridge -f '{{(index .IPAM.Config 0).Subnet}}')"

step "2. none: only loopback"
rec none_links "$(dk run --rm --network none alpine:latest ip -o link | awk -F': ' '{print $2}' | paste -sd, -)"
rec none_routes "$(dk run --rm --network none alpine:latest ip route | wc -l)"

step "3. host: the host's own network stack"
rec host_hostname_same "$( [ "$(dk run --rm --network host alpine:latest hostname)" = "$(hostname)" ] && echo yes || echo no)"
rec host_sees_docker0 "$(dk run --rm --network host alpine:latest ip -o link | grep -c ': docker0:')"
rec host_link_count_same "$( [ "$(dk run --rm --network host alpine:latest ip -o link | wc -l)" = "$(ip -o link | wc -l)" ] && echo yes || echo no)"
rec host_publish_warning "$(dk run --rm --network host -p 8080:80 alpine:latest true 2>&1 | grep -o 'Published ports are discarded when using host network mode')"

step "4. The default bridge: IPs work, names don't"
dk run -d --name nd-a alpine:latest sleep 600 >/dev/null
dk run -d --name nd-b alpine:latest sleep 600 >/dev/null
B_IP=$(ipof nd-b bridge)
rec default_bridge_ip_b "$B_IP"
rec default_ping_ip "$(ex nd-a ping -c1 -W2 "$B_IP" | grep -o '1 packets received' )"
rec default_ping_name "$(ex nd-a ping -c1 -W2 nd-b | grep -o 'bad address.*' | head -1)"
rec default_resolver_source "$(ex nd-a cat /etc/resolv.conf | grep -o "Based on host file: '[^']*'")"

step "5. Under the hood: a veth pair into a Linux bridge"
IDX=$(ex nd-a cat /sys/class/net/eth0/iflink | tr -d '\r')
rec veth_host_side "$(ip -o link | awk -v i="$IDX:" '$1==i{print $2}' | cut -d@ -f1 | cut -c1-4)"
rec veth_master "$(ip -o link | awk -v i="$IDX:" '$1==i' | grep -o 'master [a-z0-9-]*')"
rec veth_count_before "$(ip -o link | grep -c 'master docker0')"

step "6. A user-defined bridge: automatic DNS by name"
dk network create nd-net1 >/dev/null
dk run -d --name nd-web --network nd-net1 nginx:alpine >/dev/null
dk run -d --name nd-client --network nd-net1 alpine:latest sleep 600 >/dev/null
sleep 1
rec user_bridge_name "$(ip -o link show "br-$(dk network inspect nd-net1 -f '{{.Id}}' | cut -c1-12)" >/dev/null 2>&1 && echo exists || echo missing)"
rec user_resolver "$(ex nd-client cat /etc/resolv.conf | awk '/^nameserver/{print $2; exit}')"
rec user_name_lookup "$( [ "$(ex nd-client ping -c1 -W2 nd-web | head -1 | grep -o '([0-9.]*)' | tr -d '()')" = "$(ipof nd-web nd-net1)" ] && echo yes || echo no)"
rec user_wget_by_name "$(ex nd-client wget -qO- -T 3 http://nd-web/ | grep -o '<title>[^<]*' | sed 's/<title>//')"

step "7. Isolation between networks, and connecting to two"
dk network create nd-net2 >/dev/null
dk run -d --name nd-other --network nd-net2 alpine:latest sleep 600 >/dev/null
WEB_IP=$(ipof nd-web nd-net1)
rec other_by_name "$(ex nd-other wget -qO- -T 3 http://nd-web/ | grep -o 'bad address' | head -1)"
rec other_by_ip "$(ex nd-other wget -qO- -T 3 "http://$WEB_IP/" | grep -o -E 'timed out|unreachable|Connection refused' | head -1)"
dk network connect nd-net1 nd-other
rec other_after_connect "$(ex nd-other wget -qO- -T 3 http://nd-web/ | grep -o '<title>[^<]*' | sed 's/<title>//')"
rec other_interfaces "$(ex nd-other ip -o -4 addr | awk '$2!="lo"{print $2}' | sort | paste -sd, -)"
rec bridges_nd "$(dk network ls --filter name=nd-net --format '{{.Name}}' | wc -l)"

step "8. --internal: no way out"
dk network create --internal nd-int >/dev/null
dk run -d --name nd-isolated --network nd-int alpine:latest sleep 600 >/dev/null
rec internal_default_route "$(ex nd-isolated ip route | grep -c '^default')"
rec normal_default_route "$(ex nd-client ip route | grep -c '^default')"

step "9. macvlan and ipvlan (isolated: no parent interface)"
dk network create -d macvlan --subnet 10.81.0.0/24 nd-mac >/dev/null
dk run -d --name nd-m1 --network nd-mac alpine:latest sleep 600 >/dev/null
dk run -d --name nd-m2 --network nd-mac alpine:latest sleep 600 >/dev/null
M1=$(ex nd-m1 cat /sys/class/net/eth0/address | tr -d '\r'); M2=$(ex nd-m2 cat /sys/class/net/eth0/address | tr -d '\r')
rec macvlan_macs_differ "$( [ "$M1" != "$M2" ] && echo yes || echo no)"
rec macvlan_ping "$(ex nd-m1 ping -c1 -W2 nd-m2 | grep -o '1 packets received')"
rec macvlan_dummy_parent "$(ip -o link | grep -c "dm-$(dk network inspect nd-mac -f '{{.Id}}' | cut -c1-12)")"
rec macvlan_host_ping "$(ping -c1 -W1 "$(ipof nd-m2 nd-mac)" >/dev/null 2>&1 && echo reachable || echo unreachable)"
dk network create -d ipvlan --subnet 10.82.0.0/24 nd-ipv >/dev/null
dk run -d --name nd-i1 --network nd-ipv alpine:latest sleep 600 >/dev/null
dk run -d --name nd-i2 --network nd-ipv alpine:latest sleep 600 >/dev/null
I1=$(ex nd-i1 cat /sys/class/net/eth0/address | tr -d '\r'); I2=$(ex nd-i2 cat /sys/class/net/eth0/address | tr -d '\r')
rec ipvlan_macs_same "$( [ "$I1" = "$I2" ] && echo yes || echo no)"
rec ipvlan_ping "$(ex nd-i1 ping -c1 -W2 nd-i2 | grep -o '1 packets received')"

step "10. overlay needs a swarm"
rec overlay_error "$(dk network create -d overlay nd-ov 2>&1 | grep -o 'This node is not a swarm manager' | head -1)"

echo
rec networks_created "$(dk network ls --filter name=nd- --format '{{.Name}}' | wc -l)"
echo "Results saved to $OUT. Run ./verify.sh next. ./cleanup.sh removes everything."
