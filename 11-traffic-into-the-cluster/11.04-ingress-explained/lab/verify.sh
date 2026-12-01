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
check traefik_version 3.8.0 'Traefik Proxy 3.8.0'
check traefik_lb_ip assigned 'the controller gets a LoadBalancer IP'
check ingressclass_controller traefik.io/ingress-controller 'IngressClass traefik names the controller'
check no_ingress_yet 404 'no Ingress yet: 404 from the controller'
check published_host_ports_0000 0 'no host ports published on 0.0.0.0'
check host_a web-a 'host a.example.test -> web-a'
check host_b web-b 'host b.example.test (any path) -> web-b'
check host_unknown 404 'unknown host: 404'
check status_is_controller_ip yes "Ingress status shows the controller's IP"
check path_a web-a 'Prefix /a: /a'
check path_a_slash web-a '...and /a/'
check path_a_sub web-a '...and /a/x/y'
check path_ab web-a "...and /ab too (Traefik's default character-wise prefix)"
check path_b web-b 'Prefix /b -> web-b'
check path_exact web-b 'Exact /exact'
check path_exact_sub 404 '...not /exact/x'
check path_exact_slash 404 '...not /exact/'
check path_root 404 'no rule for / on that host: 404'
check strict_path_ab 404 'strictPrefixMatching: /ab no longer matches /a'
check strict_path_a_sub web-a '.../a/x/y still does'
check default_unknown_host fallback 'defaultBackend: unknown host -> fallback'
check default_unmatched_path fallback '...unmatched path -> fallback'
check default_does_not_override web-a '...matching rules still win'
check other_class_routed fallback 'class "other": not routed to web-a (falls to the catch-all)'
check other_class_status '' '...and no status address'
check no_class_assigned traefik 'default IngressClass filled in at creation'
check no_class_routed web-b '...and served'
check missing_service fallback 'missing Service, with the catch-all: fallback'
check no_endpoints fallback 'zero endpoints, with the catch-all: fallback'
check missing_service_no_default 404 'missing Service, no catch-all: 404'
check no_endpoints_no_default 404 'zero endpoints, no catch-all: 404'
check other_class_no_default 404 'class "other", no catch-all: 404'
check endpoints_back web-a 'scaled back up: web-a answers'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
