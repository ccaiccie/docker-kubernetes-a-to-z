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
between() { x=$(v "$1"); if [ "$x" -ge "$2" ] 2>/dev/null && [ "$x" -le "$3" ]; then ok "$4"; else no "$4" "$x"; fi; }
check ca_ready True 'self-signed root signs the lab CA certificate'
check issuer_ready True 'CA ClusterIssuer ready'
check ca_subject 'CN = techtohire lab CA' '...subject techtohire lab CA'
between cert_ready_seconds 0 60 'Ingress annotation: certificate ready within a minute'
check cert_created_by_shim Ingress/secure '...created by ingress-shim, owned by the Ingress'
check secret_type kubernetes.io/tls '...stored as a kubernetes.io/tls Secret'
check cert_san DNS:secure.example.test '...for secure.example.test'
check cert_issuer 'CN = techtohire lab CA' '...issued by the lab CA'
check cert_days 90 '...valid 90 days (default)'
check cert_renewal_due_days 60 '...renewal due at day 60'
check tls_section_only_https 404 'tls section only: Traefik serves no HTTPS route (404)'
check tls_section_only_http web-a '...the route stays plain HTTP'
check https_verified web-a 'router.tls annotation: HTTPS verified against the lab CA'
check https_without_ca exit=60 '...without the CA, curl refuses (exit 60)'
check served_cert_secure DNS:secure.example.test '...the served certificate is the issued one'
check served_cert_unknown_host 'CN = TRAEFIK DEFAULT CERT' 'unknown name: Traefik default certificate'
check http_after_router_tls 404 'TLS router: plain HTTP to that host now 404'
check https_only_https web-b 'websecure-only Ingress: HTTPS ok'
check https_only_http 404 '...HTTP 404'
check foreign_uri_seen /app/x 'NGINX rewrite annotation ignored by Traefik'
check reissued_new_serial yes 'Secret deleted: re-issued with a new serial'
check traefik_serves_new_cert yes '...Traefik serves the new certificate'
check https_after_reissue web-a '...HTTPS still works'
check https_verified_diag ' exit=0' 'curl verification succeeded'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
