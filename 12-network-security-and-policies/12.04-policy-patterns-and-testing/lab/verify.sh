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
check open_frontend ok 'no policy: frontend reaches web'
check open_intruder ok '...and so does the intruder'
between deny_first_failed 1 8 'deny first, allow 4 s later: some of 24 requests failed'
check deny_first_last ok '...recovered once the allow rule landed'
check allow_first_failed 0 'allow first, deny 4 s later: 0 of 24 failed'
check allow_first_intruder blocked '...and the intruder ends up blocked'
check typo_accepted web-isolate-typo 'a typo in podSelector is accepted'
check typo_intruder ok '...and protects nothing'
check typo_lint 'policy web-isolate-typo selects 0 pod(s)' 'lint: the policy selects 0 pods'
check typo_lint_unselected 'frontend,intruder,listener,streamer,web-*' 'lint: every pod is unselected'
check stream_before flowing 'open TCP stream flowing'
check stream_new_before ok '...new connections to that pod ok'
check stream_after_deny flowing 'after isolating the pod: the open stream kept flowing (kindnet)'
check stream_new_after blocked '...but new connections were blocked'
check tests_good '3/3 as expected' 'connectivity tests pass with the right policies'
check tests_broken '2/3 as expected' 'deleting the allow rule fails a test'
check tests_broken_fail 'FAIL frontend -> web:80 expected open, got closed' '...naming the broken path'
check lint_default_deny 'policy default-deny-ingress selects 6 pod(s)' 'default deny selects all 6 pods'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
