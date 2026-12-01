#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "$0")"; [ -f results.txt ] || { echo "run ./lab.sh first"; exit 1; }; . ./results.txt
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }
cnt() { echo "$1" | grep -o "$2=[0-9]*" | cut -d= -f2; }
check "round robin spreads evenly (4/4/4 of 12)"        '[ "$(cnt "$rr" lb-b1)" = 4 ] && [ "$(cnt "$rr" lb-b2)" = 4 ] && [ "$(cnt "$rr" lb-b3)" = 4 ]'
check "weight=4 gives lb-b1 the most (8 of 12)"         '[ "$(cnt "$weighted" lb-b1)" = 8 ]'
check "ip_hash pins one client to one backend"          '[ "$(echo "$iphash" | wc -w)" = 1 ]'
check "with lb-b2 down, lb-b2 got nothing"              '[ -z "$(cnt "$failover" lb-b2)" ]'
check "with lb-b2 down, every request still succeeded"  '[ "$failover_ok" = 12 ]'
check "backend sees the proxy as remote_addr"           'echo "$xff_line" | grep -q "remote_addr=$proxy_ip "'
check "X-Forwarded-For carries the real client IP"      'echo "$xff_line" | grep -q "x_forwarded_for=$client_ip"'
check "L7 /api/ always routed to lb-b3"                 '[ "$l7api" = "lb-b3=12 " ]'
check "L4 ignores the path (several backends answer)"   '[ "$(echo $l4_hosts | wc -w)" -gt 1 ]'
check "L4 adds no X-Forwarded-For"                      '[ "$l4_xff" = "x_forwarded_for=" ]'
echo "INFO  without a shared zone ($workers workers): $rr_nozone(uneven is expected on multi-core machines)"
echo; echo "$pass passed, $fail failed"; [ "$fail" -eq 0 ]
