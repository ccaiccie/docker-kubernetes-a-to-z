#!/usr/bin/env bash
# Lesson 04.03 lab: port publishing, iptables and firewalls.
# Publishes ports on 127.0.0.1 only. Builds pp-fwtools (alpine + iptables) to READ the
# host's firewall rules from a privileged, host-network container. It never changes any
# rule itself, and it only reports rules that belong to the lab's own container.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
OUT=$LAB/results.txt
P1=${PP_PORT:-8110}; P2=$((P1+1))
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
ipt() { dk run --rm --privileged --network host pp-fwtools:1 "$@" 2>/dev/null; }   # read-only listing

for img in alpine:latest nginx:alpine; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull "$img" && touch "$LAB/.pulled-${img//[:\/]/_}"; fi
done
"$LAB/cleanup.sh" --keep-image >/dev/null 2>&1 || true
: > "$OUT"
dk image inspect pp-fwtools:1 >/dev/null 2>&1 || dk build -q -t pp-fwtools:1 -f "$LAB/fwtools.Dockerfile" "$LAB" >/dev/null
rec fwtools_version "$(dk run --rm pp-fwtools:1 -V)"
rec firewall_backend "$(dk info --format '{{.FirewallBackend.Driver}}')"

step "1. Ways to publish a port"
dk run -d --name pp-web -p "127.0.0.1:$P1:80" -p 127.0.0.1::80 -p "127.0.0.1:$P2:80/udp" nginx:alpine >/dev/null
for _ in $(seq 30); do curl -s "http://127.0.0.1:$P1/" >/dev/null && break; sleep 0.2; done
rec docker_port "$(dk port pp-web | sed -E "s/127.0.0.1:[0-9]{5}/127.0.0.1:<random>/" | sort | paste -sd'|' -)"
RAND=$(dk port pp-web 80/tcp | grep -v ":$P1$" | head -1 | cut -d: -f2)
rec random_port_range "$( [ "$RAND" -ge 32768 ] 2>/dev/null && echo ephemeral || echo "other:$RAND")"
rec curl_fixed "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$P1/")"
rec curl_random "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$RAND/")"
rec listening_only_loopback "$(ss -ltn | awk -v p=":$P1" '$4 ~ p"$" {print $4}' | paste -sd, -)"

step "2. The NAT rules Docker created (only this container's)"
WEB_IP=$(dk inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' pp-web)
NAT=$(ipt -t nat -S DOCKER | grep -- "--to-destination $WEB_IP:80" || true)
rec dnat_rules "$(echo "$NAT" | grep -c DNAT)"
rec dnat_example "$(echo "$NAT" | grep -- "--dport $P1 " | grep tcp | sed -E "s/-A DOCKER //; s/ +/ /g" | head -1)"
rec filter_accept "$(ipt -S DOCKER | grep -c -- "-d $WEB_IP/32 .*--dport 80 .*-j ACCEPT" || true)"
rec prerouting_to_docker "$(ipt -t nat -S PREROUTING | grep -c -- '-j DOCKER' || true)"

step "3. The chain order that explains the ufw problem"
rec forward_policy "$(ipt -S FORWARD | awk '/^-P FORWARD/{print $3}')"
rec forward_jumps "$(ipt -S FORWARD | awk '$1=="-A" && $2=="FORWARD"{for(i=1;i<=NF;i++) if($i=="-j") print $(i+1)}' | grep '^DOCKER' | paste -sd, -)"
rec docker_user_exists "$(ipt -S DOCKER-USER >/dev/null 2>&1 && echo yes || echo no)"

step "4. docker-proxy, the userland proxy"
rec proxy_processes "$(ps -eo args | grep '[d]ocker-proxy' | grep -c -- "-host-port $P1 ")"
rec proxy_args "$(ps -eo args | grep '[d]ocker-proxy' | grep -- "-host-port $P1 " | grep -o -- '-proto [a-z]* -host-ip [0-9.]* -host-port [0-9]*' | head -1)"
curl -s "http://127.0.0.1:$P1/" >/dev/null
GW=$(dk network inspect bridge -f '{{(index .IPAM.Config 0).Gateway}}')
rec client_ip_seen "$(dk logs pp-web 2>/dev/null | awk '/GET \/ /{print $1}' | tail -1)"
rec bridge_gateway "$GW"

step "5. Unpublished ports and other networks"
dk network create pp-other >/dev/null
dk run -d --name pp-client --network pp-other alpine:latest sleep 600 >/dev/null
rec other_network_to_web "$(dk exec pp-client wget -qO- -T 3 "http://$WEB_IP/" 2>&1 | grep -o -E 'timed out|unreachable|refused' | head -1 || true)"
dk run -d --name pp-same alpine:latest sleep 600 >/dev/null
rec same_network_to_web "$(dk exec pp-same wget -qO- -T 3 "http://$WEB_IP/" 2>/dev/null | grep -o '<title>[^<]*' | sed 's/<title>//' || true)"

step "6. A port can only be published once"
set +e; err=$(dk run -d --name pp-web2 -p "127.0.0.1:$P1:80" nginx:alpine 2>&1); set -e
rec duplicate_publish_error "$(echo "$err" | grep -o -E 'port is already allocated|address already in use' | head -1)"
dk rm -f pp-web2 >/dev/null 2>&1 || true

step "7. Stopping the container removes its rules"
dk stop pp-web >/dev/null
rec dnat_rules_after_stop "$(ipt -t nat -S DOCKER | grep -c -- "--to-destination $WEB_IP:80" || true)"
rec proxy_after_stop "$(ps -eo args | grep '[d]ocker-proxy' | grep -c -- "-host-port $P1 " || true)"

echo
echo "Results saved to $OUT. Run ./verify.sh next."
