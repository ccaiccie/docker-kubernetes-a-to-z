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
check web_pool lb3-default 'a Service without annotations gets the auto-assign pool'
check reserved_pool lb3-reserved 'metallb.io/address-pool picks the reserved pool'
check reserved_ip_range in-reserved-range '...an address from its range'
check fifth_service '<pending>' 'default pool used up: the 5th Service stays pending'
check fifth_service_event 'no available IPs' '...with an event saying so'
check reserved_not_used_automatically yes '...and the autoAssign=false pool is not used for it'
check fifth_after_delete assigned 'freeing one address: the 5th Service gets it'
check shared_same_ip yes 'allow-shared-ip: two Services, one address'
check shared_port_80 ok '...port 80 answers'
check shared_port_8080 ok '...port 8080 answers'
check cp_excluded_label true 'control plane carries exclude-from-external-load-balancers'
check web_announcer_is_worker yes '...so a worker announces'
check before_failover ok 'before failover: the address answers'
between failover_seconds 1 60 'freezing the announcing node: back within a minute'
check after_failover ok '...answers again'
check new_announcer_differs yes '...from the other worker'
check after_unpause ok 'after unpausing: still answers'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
