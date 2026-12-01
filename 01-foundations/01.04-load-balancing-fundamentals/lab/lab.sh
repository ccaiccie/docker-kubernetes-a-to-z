#!/usr/bin/env bash
# Lesson 01.04 lab: nginx load balancer in front of three nginx backends on a private network.
# Creates: network lb-net, containers lb-b1 lb-b2 lb-b3 lb-proxy (all removed by cleanup.sh). Never prunes.
set -uo pipefail
cd "$(dirname "$0")"
IMG=nginx:alpine; N="${N:-12}"
step() { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }
docker image inspect $IMG >/dev/null 2>&1 || { docker pull -q $IMG >/dev/null && touch .pulled-nginx; }
docker rm -f lb-b1 lb-b2 lb-b3 lb-proxy >/dev/null 2>&1; docker network rm lb-net >/dev/null 2>&1
docker network create lb-net >/dev/null
for b in lb-b1 lb-b2 lb-b3; do
  docker run -d --name $b --hostname $b --network lb-net -v "$PWD/conf/backend.conf:/etc/nginx/conf.d/default.conf:ro" $IMG >/dev/null
done
: > results.txt
lb() { # method-line [extra sed expression]
  sed -e "s|__METHOD__|$1|" -e "${2:-s|^\$||}" conf/lb-template.conf > conf/lb.conf
  docker rm -f lb-proxy >/dev/null 2>&1
  docker run -d --name lb-proxy --network lb-net -v "$PWD/conf/lb.conf:/etc/nginx/conf.d/default.conf:ro" \
     -v "$PWD/conf/stream.conf:/etc/nginx/stream.conf:ro" $IMG \
     sh -c 'grep -q "include /etc/nginx/stream.conf" /etc/nginx/nginx.conf || echo "include /etc/nginx/stream.conf;" >> /etc/nginx/nginx.conf; exec nginx -g "daemon off;"' >/dev/null
  sleep 1
}
hit() { # count which backend answered N requests (from a client container on the same network)
  docker run --rm --network lb-net alpine sh -c "for i in \$(seq $N); do wget -qO- http://lb-proxy$1; done" | awk '{print $1}' | sort | uniq -c | awk '{printf "%s=%s ", $2, $1} END {print ""}'
}
docker image inspect alpine >/dev/null 2>&1 || { docker pull -q alpine >/dev/null && touch .pulled-alpine; }

step "1. Round robin (default): $N requests"
lb ""; r=$(hit /); echo "$r"; echo "rr='$r'" >> results.txt
step "1b. Same round robin WITHOUT a shared zone (each nginx worker keeps its own counter)"
lb "" '/zone app 64k;/d'; r=$(hit /); echo "$r"; echo "rr_nozone='$r'" >> results.txt
echo "workers=$(docker exec lb-proxy sh -c 'ps | grep -c "[n]ginx: worker"')" >> results.txt
step "2. Weighted round robin: lb-b1 weight=4"
lb "" 's|server lb-b1:80 max_fails|server lb-b1:80 weight=4 max_fails|'; grep -m1 weight conf/lb.conf
r=$(hit /); echo "$r"; echo "weighted='$r'" >> results.txt
step "3. ip_hash: same client → same backend (session affinity)"
lb "ip_hash;"; r=$(hit /); echo "$r"; echo "iphash='$r'" >> results.txt
step "4. least_conn"
lb "least_conn;"; r=$(hit /); echo "$r"; echo "leastconn='$r'" >> results.txt
step "5. A backend dies: stop lb-b2, keep sending (round robin)"
lb ""; echo "b2_ip=$(docker inspect -f '{{(index .NetworkSettings.Networks "lb-net").IPAddress}}' lb-b2)" >> results.txt; docker stop lb-b2 >/dev/null
r=$(hit /); echo "$r"; echo "failover='$r'" >> results.txt
ok=$(docker run --rm --network lb-net alpine sh -c "ok=0; for i in \$(seq $N); do wget -qO- http://lb-proxy/ >/dev/null && ok=\$((ok+1)); done; echo \$ok")
echo "successful responses: $ok/$N (nginx retried on the next server: proxy_next_upstream error timeout)"; echo "failover_ok=$ok" >> results.txt
docker logs lb-proxy 2>&1 | grep -m1 -oE "connect\(\) failed .*upstream: \"[^\"]*\"" ; docker start lb-b2 >/dev/null
step "6. What the backend sees: remote_addr vs X-Forwarded-For"
c=$(docker run --rm --network lb-net alpine sh -c "ip -4 -o addr show eth0 | awk '{print \$4}' | cut -d/ -f1; wget -qO- http://lb-proxy/")
echo "$c"; echo "xff_line='$(echo "$c" | tail -1)'" >> results.txt; echo "client_ip=$(echo "$c" | head -1)" >> results.txt
echo "proxy_ip=$(docker inspect -f '{{(index .NetworkSettings.Networks "lb-net").IPAddress}}' lb-proxy)" >> results.txt
step "7. Layer 7 can route by path: /api/ always goes to lb-b3"
r=$(hit /api/x); echo "$r"; echo "l7api='$r'" >> results.txt
step "8. Layer 4 (TCP :9000) only forwards bytes: no path routing, no X-Forwarded-For"
r=$(docker run --rm --network lb-net alpine sh -c "for i in \$(seq 6); do wget -qO- http://lb-proxy:9000/api/x; done")
echo "$r"; echo "l4_hosts='$(echo "$r" | awk '{print $1}' | sort -u | tr '\n' ' ')'" >> results.txt
echo "l4_xff='$(echo "$r" | head -1 | grep -o 'x_forwarded_for=.*')'" >> results.txt
echo; echo "Next: ./verify.sh   then   ./cleanup.sh"
