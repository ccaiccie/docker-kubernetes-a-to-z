#!/usr/bin/env bash
# Lesson 04.02 lab: user-defined networks and DNS.
# Creates networks and containers named dns-*. Publishes no ports.
# Note: busybox nslookup appends your host's DNS search domain first, so names
# here are looked up with a trailing dot ("api.") which means "this is a complete name".
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
OUT=$LAB/results.txt
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
ex() { dk exec "$@" 2>&1 || true; }
ipof() { dk inspect -f "{{(index .NetworkSettings.Networks \"$2\").IPAddress}}" "$1"; }
lookup() { ex "$1" nslookup "$2." | awk '/^Address/ && !/127.0.0.11/{print $2}' | sort | paste -sd, -; }
api() { # api <name> <network> [extra docker run args...]: an nginx that answers with its own name
  local n=$1 net=$2; shift 2
  dk run -d --name "$n" --network "$net" "$@" nginx:alpine \
    sh -c "echo $n > /usr/share/nginx/html/index.html && exec nginx -g 'daemon off;'" >/dev/null; }

for img in alpine:latest nginx:alpine; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull "$img" && touch "$LAB/.pulled-${img//[:\/]/_}"; fi
done
"$LAB/cleanup.sh" >/dev/null 2>&1 || true
: > "$OUT"

step "1. The embedded DNS server"
dk network create dns-net >/dev/null
dk run -d --name dns-client --network dns-net alpine:latest sleep 900 >/dev/null
rec resolver "$(ex dns-client cat /etc/resolv.conf | awk '/^nameserver/{print $2}' | paste -sd, -)"
rec resolver_has_ext_servers "$(ex dns-client cat /etc/resolv.conf | grep -c 'ExtServers:' || true)"
rec forwarded_external "$(ex dns-client nslookup docker.com. | awk '/^Address/ && !/127.0.0.11/' | grep -c Address)"

step "2. Names: container name, hostname, name.network and reverse lookup"
api dns-web dns-net --hostname webhost
sleep 1
WEB=$(ipof dns-web dns-net)
rec by_container_name "$( [ "$(lookup dns-client dns-web)" = "$WEB" ] && echo yes || echo no)"
rec by_hostname "$( [ "$(lookup dns-client webhost)" = "$WEB" ] && echo yes || echo no)"
rec dns_names "$(dk inspect -f '{{(index .NetworkSettings.Networks "dns-net").DNSNames}}' dns-web | sed "s/$(dk inspect -f '{{.Id}}' dns-web | cut -c1-12)/<short-id>/")"
rec by_name_dot_network "$( [ "$(lookup dns-client dns-web.dns-net)" = "$WEB" ] && echo yes || echo no)"
rec reverse_lookup "$(ex dns-client nslookup "$WEB" | grep -o 'name = [a-z.-]*' | head -1)"
rec own_hostname "$(ex dns-web hostname)"
rec etc_hosts_lines "$(ex dns-client cat /etc/hosts | grep -vc '^#')"

step "3. One alias, three containers: round-robin DNS"
for i in 1 2 3; do api dns-api$i dns-net --network-alias api; done
sleep 1
rec alias_records "$(lookup dns-client api | tr ',' '\n' | grep -c .)"
: > "$LAB/.hits"
for _ in $(seq 30); do ex dns-client wget -qO- -T 2 http://api/ >> "$LAB/.hits"; done
rec alias_hits "$(sort "$LAB/.hits" | uniq -c | awk '{print $2":"$1}' | paste -sd, -)"
rec alias_hits_total "$(grep -c . "$LAB/.hits")"
rm -f "$LAB/.hits"

step "4. A stopped container leaves DNS immediately"
dk stop dns-api2 >/dev/null
rec alias_records_after_stop "$(lookup dns-client api | tr ',' '\n' | grep -c .)"
rec stopped_name "$(ex dns-client nslookup dns-api2. | grep -c 'NXDOMAIN\|can.t find' || true)"
dk start dns-api2 >/dev/null; sleep 1
rec alias_records_after_start "$(lookup dns-client api | tr ',' '\n' | grep -c .)"

step "5. Aliases are scoped to a network"
dk network create dns-net2 >/dev/null
dk run -d --name dns-client2 --network dns-net2 alpine:latest sleep 900 >/dev/null
dk network connect --alias db-primary dns-net2 dns-web
rec alias_on_net2 "$( [ "$(lookup dns-client2 db-primary)" = "$(ipof dns-web dns-net2)" ] && echo yes || echo no)"
rec alias_not_on_net1 "$(ex dns-client nslookup db-primary. | grep -c 'NXDOMAIN\|can.t find' || true)"
rec api_not_on_net2 "$(ex dns-client2 nslookup api. | grep -c 'NXDOMAIN\|can.t find' || true)"
rec web_has_two_ips "$(dk inspect -f '{{len .NetworkSettings.Networks}}' dns-web)"

step "6. --add-host and host-gateway"
dk run -d --name dns-hosts --network dns-net --add-host legacy-db:10.99.0.5 --add-host host.docker.internal:host-gateway alpine:latest sleep 900 >/dev/null
rec add_host_entry "$(ex dns-hosts grep legacy-db /etc/hosts | awk '{print $1, $2}')"
rec host_gateway_ip "$(ex dns-hosts grep host.docker.internal /etc/hosts | awk '{print $1}')"
rec docker0_ip "$(ip -o -4 addr show docker0 | awk '{print $4}' | cut -d/ -f1)"
rec add_host_not_dns "$(ex dns-client nslookup legacy-db. | grep -c 'NXDOMAIN\|can.t find' || true)"

step "7. Custom DNS settings"
dk run -d --name dns-custom --network dns-net --dns 192.0.2.53 --dns-search corp.example --dns-opt ndots:2 alpine:latest sleep 900 >/dev/null
RC=$(ex dns-custom cat /etc/resolv.conf)
rec custom_nameserver "$(echo "$RC" | awk '/^nameserver/{print $2}' | paste -sd, -)"
rec custom_search "$(echo "$RC" | awk '/^search/{print $2}')"
rec custom_options "$(echo "$RC" | awk '/^options/' | grep -o 'ndots:[0-9]*')"
rec custom_ext_servers "$(echo "$RC" | grep -o 'ExtServers: \[[^]]*\]' | head -1)"
rec custom_still_resolves_containers "$( [ "$(lookup dns-custom dns-web)" = "$WEB" ] && echo yes || echo no)"

step "8. The default bridge has no embedded DNS"
dk run -d --name dns-oldstyle alpine:latest sleep 900 >/dev/null
rec default_bridge_resolver_is_embedded "$(ex dns-oldstyle cat /etc/resolv.conf | grep -c '^nameserver 127.0.0.11' || true)"

echo
rec containers "$(dk ps -a --format '{{.Names}}' | grep -c '^dns-')"
echo "Results saved to $OUT. Run ./verify.sh next. ./cleanup.sh removes everything."
