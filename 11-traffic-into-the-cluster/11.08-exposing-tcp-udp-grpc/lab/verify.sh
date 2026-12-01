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
check gateway_programmed 'True Programmed' 'Gateway with HTTP, TLS, TCP and UDP listeners programmed'
check listener_http_programmed 'True Programmed' 'HTTP listener programmed'
check listener_http_kinds HTTPRoute,GRPCRoute '...accepts HTTPRoute and GRPCRoute'
check listener_tls_passthrough_programmed 'True Programmed' 'TLS passthrough listener programmed'
check listener_tls_passthrough_kinds TLSRoute '...accepts TLSRoute'
check listener_tcp_programmed 'True Programmed' 'TCP listener programmed'
check listener_tcp_kinds TCPRoute '...accepts TCPRoute'
check listener_udp_programmed 'null null' 'UDP listener: no status from Traefik'
check listener_udp_kinds '' '...and no supported kinds'
check tcp_reply 'app=tcp-echo got=hello-gateway' 'TCPRoute: plain TCP echo through the Gateway'
check tcproute_accepted 'True Accepted' '...TCPRoute Accepted'
check passthrough_reply 'app=secure-web tls-terminated-by=backend sni=pass.example.test' "TLSRoute passthrough: verified with the backend's own certificate"
check passthrough_cert_subject 'CN = secure-web backend' "...the certificate is the backend's, not the gateway's"
check tlsroute_accepted 'True Accepted' '...TLSRoute Accepted'
check passthrough_other_sni 404 'TLS to an unrouted name: 404 from the gateway itself'
check other_sni_cert 'CN=TRAEFIK DEFAULT CERT' "...with the gateway's default certificate"
check grpcroute_accepted 'True Accepted' 'GRPCRoute Accepted'
check grpcroute_resolved 'True ResolvedRefs' '...ResolvedRefs'
check udproute_status 'no status' 'UDPRoute: the controller never reports on it'
check udp_listener_attached 0 '...0 routes attached to the UDP listener'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
