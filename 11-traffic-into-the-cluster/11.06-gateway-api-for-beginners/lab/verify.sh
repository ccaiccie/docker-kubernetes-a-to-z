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
check crd_count 10 'Gateway API v1.7.0 standard: 10 CRDs'
check bundle_version v1.7.0 '...bundle-version v1.7.0'
check channel standard '...standard channel'
check gatewayclass_accepted 'True Handled' 'GatewayClass traefik accepted by the controller'
check gatewayclass_scope false 'GatewayClass is cluster-scoped'
check gateway_accepted 'True Accepted' 'Gateway accepted'
check gateway_programmed 'True Programmed' 'Gateway programmed'
check gateway_address_is_lb yes "Gateway status address = Traefik's LoadBalancer IP"
check listener_attached_before 0 'listener: 0 attached routes'
check before_routes 404 'no routes: 404'
check route_a web-a 'route-a (allowed namespace): a.example.test -> web-a'
check route_a_accepted 'True Accepted' '...Accepted'
check route_a_resolved 'True ResolvedRefs' '...ResolvedRefs'
check listener_attached_after 1 'listener: 1 attached route'
check other_host 404 'other host: 404'
check route_b_unlabelled 404 'route-b from an unlabelled namespace: not routed'
check route_b_accepted 'False NotAllowedByListeners' '...status NotAllowedByListeners'
check route_b_labelled web-b 'namespace labelled: route-b works'
check route_b_accepted_after 'True Accepted' '...and is Accepted'
check cross_without_grant 500 'cross-namespace backend without ReferenceGrant: 500'
check cross_resolved_without 'False RefNotPermitted' '...ResolvedRefs False RefNotPermitted'
check cross_with_grant web-c 'with a ReferenceGrant: web-c'
check cross_resolved_with 'True ResolvedRefs' '...ResolvedRefs True'
check cross_rest_of_host web-a 'rest of the host unchanged'
check path_prefix web-a 'PathPrefix /a matches /a/x'
check path_prefix_partial 404 '...not /ab (element-wise)'
check path_exact web-a 'Exact /exact'
check path_exact_sub 404 '...not /exact/x'
check route_kinds_on_listener 'HTTPRoute GRPCRoute' 'HTTP listener supports HTTPRoute and GRPCRoute'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
