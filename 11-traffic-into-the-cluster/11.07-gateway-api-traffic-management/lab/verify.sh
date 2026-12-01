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
check gateway_programmed True 'Gateway programmed'
between split_web_b_of_200 10 30 'weights 90/10: about 10% of 200 requests to web-b'
check header_absent web-a 'no X-Canary header: web-a'
check header_present web-b 'X-Canary: true -> web-b'
check header_other_value web-a 'X-Canary: false -> web-a'
check redirect_code 301 'RequestRedirect: 301'
check redirect_location http://filters.example.test/new '...to /new'
check rewrite_uri_seen /users/7 'URLRewrite: /api/users/7 arrives as /users/7'
check request_header_added added-by-gateway 'RequestHeaderModifier sets X-Lab'
check response_header_set gateway-api 'ResponseHeaderModifier sets X-Served-By'
check mirror_client_got web-a 'RequestMirror: the client gets web-a'
check mirror_copies_at_web_b 5 '...and web-b receives a copy of each of 5 requests'
check no_timeout_code 200 'slow backend, no timeout: 200'
between no_timeout_seconds 3 5 '...after about 3 s'
check timeout_code 504 'timeouts.request 1s: 504'
between timeout_seconds 1 2 '...after about 1 s'
check no_retry_503_of_10 5 'flaky backend, no retry: 5 of 10 are 503'
check retry_200_of_10 10 'retry attempts 2 on 503: 10 of 10 succeed'
check retry_route_accepted 'True Accepted' 'retry route accepted'
for r in split header filters slow; do check ${r}_accepted 'True Accepted' "route $r accepted"; done
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
