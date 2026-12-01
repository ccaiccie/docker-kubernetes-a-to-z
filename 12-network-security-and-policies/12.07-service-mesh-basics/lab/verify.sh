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
check frontend_identity URI:spiffe://cluster.local/ns/shop/sa/frontend "frontend certificate carries a SPIFFE-style identity"
check cert_lifetime_hours 24 "certificates live 24 hours"
check backend_sidecar_kind "sidecar restartPolicy=Always" "proxy is a native sidecar"
check backend_sidecar_running "true true" "...started and ready"
check backend_app_listens 1 "backend app listens on 127.0.0.1 only"
check frontend_via_sidecar "app=backend caller=CN=frontend" "plain HTTP to localhost, mTLS between pods, caller identity passed on"
check tls_version TLSv1.3 "TLS 1.3 on the wire"
check no_cert "400 exit=0" "no client certificate: 400"
check no_cert_message "No required SSL certificate was sent" "...no required SSL certificate"
check plain_http "400 exit=0" "plain HTTP to the TLS port: 400"
check app_port_direct "000 exit=7" "straight to the app port: connection refused"
check impostor "403 exit=0" "same CA, wrong identity: 403"
check impostor_message "denied: CN=impostor" "...denied by identity"
check rogue_ca "400 exit=0" "right name, untrusted CA: rejected"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
