#!/usr/bin/env bash
# Lesson 04.04 lab: a reverse proxy in front of containers (NGINX, then Traefik).
# Containers and networks are named rp-*. Published ports: 127.0.0.1:8180 (http),
# 127.0.0.1:8443 (https) for NGINX and 127.0.0.1:8280 for Traefik.
# Traefik reads the Docker socket read-only, which is effectively root access: lab only.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
OUT=$LAB/results.txt
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
backend() { # backend <name> <alias> [labels...]
  local n=$1 a=$2; shift 2
  dk run -d --name "$n" --hostname "$n" --network rp-net --network-alias "$a" \
    -v "$LAB/conf/backend.conf:/etc/nginx/conf.d/default.conf:ro" "$@" nginx:alpine >/dev/null; }
https() { curl -s --cacert "$LAB/certs/site.crt" --resolve "$1:8443:127.0.0.1" "https://$1:8443${2:-/}"; }
dist() { # dist <host> <n>: which backends answered n requests
  for _ in $(seq "$2"); do https "$1" | awk '{print $1}'; done | sort | uniq -c | awk '{print $2":"$1}' | paste -sd, -; }
tdist() { for _ in $(seq "$1"); do curl -s -H 'Host: api.localhost' http://127.0.0.1:8280/ | awk '{print $1}'; done | sort | uniq -c | awk '{print $2":"$1}' | paste -sd, -; }

for img in nginx:alpine traefik:v3; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull "$img" && touch "$LAB/.pulled-${img//[:\/]/_}"; fi
done
"$LAB/cleanup.sh" --keep-certs >/dev/null 2>&1 || true
: > "$OUT"

step "0. A self-signed certificate for shop.localhost, shop-dyn.localhost and blog.localhost"
mkdir -p "$LAB/certs"
if [ ! -f "$LAB/certs/site.crt" ]; then
  openssl req -x509 -newkey rsa:2048 -nodes -days 7 -subj "/CN=rp lab" \
    -addext "subjectAltName=DNS:shop.localhost,DNS:shop-dyn.localhost,DNS:blog.localhost" \
    -keyout "$LAB/certs/site.key" -out "$LAB/certs/site.crt" 2>/dev/null
  chmod 644 "$LAB/certs/site.key"
fi
rec cert_sans "$(openssl x509 -in "$LAB/certs/site.crt" -noout -ext subjectAltName | tail -1 | tr -d ' ')"

step "1. Backends on a private network, nothing published"
dk network create rp-net >/dev/null
backend rp-shop-1 shop; backend rp-shop-2 shop; backend rp-blog-1 blog
rec backends_published_ports "$(dk ps --filter name=rp- --format '{{.Ports}}' | grep -c '127.0.0.1' || true)"

step "2. NGINX: one front door, routing by host name, TLS"
dk run -d --name rp-nginx --network rp-net -p 127.0.0.1:8180:80 -p 127.0.0.1:8443:443 \
  -v "$LAB/conf/proxy.conf:/etc/nginx/conf.d/default.conf:ro" -v "$LAB/certs:/etc/nginx/certs:ro" nginx:alpine >/dev/null
for _ in $(seq 40); do https shop.localhost >/dev/null 2>&1 && break; sleep 0.25; done
rec http_redirect "$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' -H 'Host: shop.localhost' http://127.0.0.1:8180/cart)"
rec tls_verify "$(curl -s -o /dev/null -w '%{ssl_verify_result}' --cacert "$LAB/certs/site.crt" --resolve shop.localhost:8443:127.0.0.1 https://shop.localhost:8443/)"
rec shop_answer "$(https shop.localhost | awk '{print $2, $4}')"
rec blog_answer "$(https blog.localhost | awk '{print $1}')"
rec unknown_host "$(curl -sk -o /dev/null -w '%{http_code}' --resolve nothere.localhost:8443:127.0.0.1 https://nothere.localhost:8443/)"
rec xff_seen "$(https shop.localhost | grep -o 'xff=[0-9.]*' | sed 's/[0-9]*$/x/')"
rec shop_split_10 "$(dist shop.localhost 10)"

step "3. Scale up: a third shop replica"
backend rp-shop-3 shop
sleep 4
rec static_after_scale "$(dist shop.localhost 12)"
rec dynamic_after_scale "$(dist shop-dyn.localhost 12)"
dk exec rp-nginx nginx -s reload >/dev/null 2>&1; sleep 1
rec static_after_reload "$(dist shop.localhost 12)"

step "4. A replica dies"
dk stop rp-shop-2 >/dev/null
sleep 4
CODES=$(for _ in $(seq 12); do curl -s -o /dev/null -w '%{http_code}\n' --cacert "$LAB/certs/site.crt" --resolve shop.localhost:8443:127.0.0.1 https://shop.localhost:8443/; done | sort | uniq -c | awk '{print $2":"$1}' | paste -sd, -)
rec static_codes_after_stop "$CODES"
rec dynamic_after_stop "$(dist shop-dyn.localhost 12)"
rec nginx_error_log "$(dk logs rp-nginx 2>&1 | grep -o 'upstream timed out ([0-9]*: [A-Za-z ]*)\|upstream server temporarily disabled\|connect() failed ([0-9]*: [A-Za-z ]*)' | sort -u | paste -sd'|' -)"

step "5. Traefik: discovery from Docker labels"
dk run -d --name rp-traefik --network rp-net -p 127.0.0.1:8280:80 \
  -v /var/run/docker.sock:/var/run/docker.sock:ro traefik:v3 \
  --entrypoints.web.address=:80 --providers.docker=true --providers.docker.exposedbydefault=false \
  --providers.docker.network=rp-net >/dev/null
LBL=(--label traefik.enable=true --label 'traefik.http.routers.api.rule=Host(`api.localhost`)' --label traefik.http.services.api.loadbalancer.server.port=80)
backend rp-api-1 api "${LBL[@]}"; backend rp-api-2 api "${LBL[@]}"
for _ in $(seq 40); do [ "$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: api.localhost' http://127.0.0.1:8280/)" = 200 ] && break; sleep 0.25; done
rec traefik_version "$(dk exec rp-traefik traefik version 2>/dev/null | awk '/^Version/{print $2}')"
rec traefik_split_10 "$(tdist 10)"
s=$(date +%s%N); backend rp-api-3 api "${LBL[@]}"
for _ in $(seq 80); do tdist 6 | grep -q rp-api-3 && break; sleep 0.25; done; e=$(date +%s%N)
rec traefik_new_replica_s "$(printf '%.1f' "$(echo "($e - $s)/1000000000" | bc -l)")"
rec traefik_split_after_add "$(tdist 12)"
dk stop rp-api-1 >/dev/null; sleep 2
rec traefik_after_stop "$(tdist 12)"
rec traefik_unlabeled_ignored "$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: blog.localhost' http://127.0.0.1:8280/)"
rec traefik_xfh "$(curl -s -H 'Host: api.localhost' http://127.0.0.1:8280/ | grep -o 'proto=[a-z]*')"

echo
echo "Results saved to $OUT. Run ./verify.sh next."
