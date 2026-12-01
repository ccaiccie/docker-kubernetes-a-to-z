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
check policies_at_start 0 'no NetworkPolicies at the start'
check start_client_web ok 'default allow: client to web'
check start_intruder_web ok '...intruder to web'
check start_intruder_api ok '...intruder to api'
check enforcer kindnet "enforced by kind's network plugin, kindnet"
check iso_client_web blocked 'web-isolate: client blocked'
check iso_intruder_web blocked '...intruder blocked'
check iso_intruder_api ok '...api (not selected) still open'
check iso_web_still_ready True "...web stays Ready (the node's probes are allowed)"
check iso_web_ready_after_10s 'True restarts=0' '...still Ready, no restarts'
check iso_web_egress ok '...web can still call out (egress not isolated)'
check allow_client_web ok 'allow app=client on TCP 80: client ok'
check allow_intruder_web blocked '...intruder still blocked'
check allow_client_podip ok '...same result by pod IP: client ok'
check allow_intruder_podip blocked '...intruder blocked'
check add_intruder_web ok 'second allow policy: intruder ok'
check add_client_web ok '...client still ok (policies add up)'
check add_policies 'web-allow-client,web-allow-intruder,web-isolate' '...three policies'
check removed_intruder_web blocked 'remove it: intruder blocked again'
check relabel_intruder_web ok 'relabel intruder app=client: allowed'
between relabel_seconds 0 30 '...within seconds'
check relabel_back blocked 'label back: blocked again'
check open_again ok 'all policies deleted: open again'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
