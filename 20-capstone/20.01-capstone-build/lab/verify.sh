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
check gateway_programmed True 'platform Gateway programmed'
check route_accepted True "shop's HTTPRoute accepted"
check pvc_bound Bound "database PVC bound"
check ready 'db=1 api=2 frontend=2' 'all tiers ready'
check all_have_requests true 'every container has CPU and memory requests'
check frontend_page 'shop frontend' 'frontend through the gateway'
check api_health ok 'API through gateway -> frontend -> api'
check visits_consecutive yes 'visits recorded in PostgreSQL, counting up by one'
check api_replicas_answering 2 'both API replicas answer'
check visits_continue_after_db_restart yes 'the count continues after a database pod restart'
check intruder_to_db blocked 'another namespace -> db: blocked'
check intruder_to_api blocked 'another namespace -> api: blocked'
check intruder_to_frontend blocked 'another namespace -> frontend: blocked'
check frontend_to_db blocked 'frontend -> db: blocked'
check frontend_egress_internet blocked 'frontend -> internet: blocked'
check secret_in_frontend_env no 'frontend has no database password'
check secret_in_api_env yes 'API has it'
between rollout_requests 50 60 'rolling update under traffic: requests recorded'
check rollout_failures 0 '...0 failed'
check frontend_revision 2 '...frontend at revision 2'
check pdb_allowed 1 'PDB allows 1 disruption'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
