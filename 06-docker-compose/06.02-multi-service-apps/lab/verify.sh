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
check published_port 8150 "WEB_PORT from .env is interpolated"
check db_image postgres:15-alpine "POSTGRES_TAG from .env is interpolated"
check api_env_db_host db "env_file values reach the api"
check shell_beats_dotenv 9999 "a shell variable beats .env"
check networks back,front "two networks are defined"
check health_db healthy "db is healthy after up --wait"
check health_cache healthy "cache is healthy after up --wait"
check health_api healthy "api is healthy after up --wait"
awk -v a="$(v api_started_after_db_s)" 'BEGIN{exit !(a>1)}' && ok "api started only after db was healthy" || no "api start delay" "$(v api_started_after_db_s)"
awk -v a="$(v web_started_after_api_s)" 'BEGIN{exit !(a>1)}' && ok "web started only after api was healthy" || no "web start delay" "$(v web_started_after_api_s)"
check race_api_exit 1 "without a health condition the api starts too early and exits 1"
v race_api_error | grep -q 'connection refused' && ok "...because the database refused the connection" || no "race error" "$(v race_api_error)"
check race_db_ready_later yes "...although the database was ready seconds later"
check web_resolves_api yes "web reaches api on front"
check web_resolves_db no "web cannot even resolve db"
check api_resolves_db yes "api reaches db on back"
check api_resolves_cache yes "api reaches cache on back"
check db_default_routes 0 "db has no default route (internal network)"
check published_services ms-web-1 "only web publishes a port"
v first_request | grep -q '^multi-service demo | visits=1 (cache miss) | served by <container>$' && ok "first request: a cache miss" || no "first request" "$(v first_request)"
check fifth_request "visits=5 (cache hit)" "later requests are cache hits"
check db_rows 5 "the database holds every visit"
check redis_value 5 "the cache holds the same count"
check after_cache_restart "visits=6 (cache miss)" "a restarted cache is empty, and is refilled from the database"
check cache_down_http 200 "with the cache stopped the app still works"
v cache_down_response | grep -q '(cache down)$' && ok "...and says the cache is down" || no "cache down" "$(v cache_down_response)"
check cache_down_api_health healthy "...and the api stays healthy"
check db_down_http 503 "with the database stopped the app returns 503"
check db_down_api_health unhealthy "...and the api becomes unhealthy"
check api_restarts_while_unhealthy 0 "Docker does not restart an unhealthy container"
check after_recovery_http 200 "the app recovers when the database returns"
check password_in_db_inspect 0 "the password is not in db's inspect output"
check password_in_api_inspect 0 "the password is not in api's inspect output"
check secret_mounted_at db_password "the secret is a file in /run/secrets"
check after_down_containers 0 "down -v removes the containers"
check after_down_volumes 0 "down -v removes the volume"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
