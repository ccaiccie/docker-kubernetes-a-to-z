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
has() { v "$1" | grep -q -- "$2" && ok "$3" || no "$3" "$(v "$1")"; }
hasnt() { v "$1" | grep -q -- "$2" && no "$3" "$(v "$1")" || ok "$3"; }
check backends_published_ports 0 "backends publish no ports"
check http_redirect "301 https://shop.localhost:8443/cart" "port 80 redirects to HTTPS, keeping the path"
check tls_verify 0 "the certificate verifies against the lab CA file"
check shop_answer "host=shop.localhost proto=https" "backend sees the original Host and proto=https"
check blog_answer rp-blog-1 "blog.localhost routes to the blog backend"
check unknown_host 404 "unknown host names get the default 404"
has xff_seen "xff=172." "backend receives X-Forwarded-For"
check shop_split_10 "rp-shop-1:5,rp-shop-2:5" "round robin across two replicas: 5/5"
hasnt static_after_scale rp-shop-3 "static upstream ignores a new replica"
has dynamic_after_scale rp-shop-3 "dynamic (resolve) upstream picks it up"
has static_after_reload rp-shop-3 "nginx -s reload makes the static upstream see it"
check static_codes_after_stop "200:12" "a dead replica: still 12/12 OK (proxy_next_upstream)"
hasnt dynamic_after_stop rp-shop-2 "dynamic upstream drops the stopped replica"
has nginx_error_log "upstream" "nginx logged the failed upstream"
check traefik_split_10 "rp-api-1:5,rp-api-2:5" "Traefik balances two labeled containers"
has traefik_split_after_add rp-api-3 "Traefik adds a new replica automatically"
hasnt traefik_after_stop rp-api-1 "Traefik removes a stopped replica"
check traefik_unlabeled_ignored 404 "unlabeled containers are not exposed"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
