#!/usr/bin/env bash
# Lesson 06.02 lab: a multi-service app (web, api, db, cache) with Compose.
# Projects "ms" and "ms-race". Publishes 127.0.0.1:8150 only. Builds ms-api.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
OUT=$LAB/results.txt
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
dc() { dk compose --project-directory "$LAB/app" "$@"; }
hit() { curl -s -m 6 http://127.0.0.1:8150/; }
code() { curl -s -m 6 -o /dev/null -w '%{http_code}' http://127.0.0.1:8150/; }
health() { dk inspect -f '{{.State.Health.Status}}' "$1"; }
started() { dk inspect -f '{{.State.StartedAt}}' "$1" | xargs -I{} date -d {} +%s.%N; }

for img in nginx:alpine golang:alpine alpine:latest postgres:15-alpine redis:alpine; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull "$img" && touch "$LAB/.pulled-${img//[:\/]/_}"; fi
done
"$LAB/cleanup.sh" --keep-image >/dev/null 2>&1 || true
: > "$OUT"
# A random, lab-only database password, read by both db and api as a Compose secret.
mkdir -p "$LAB/app/secrets"
head -c 18 /dev/urandom | od -An -tx1 | tr -d ' \n' > "$LAB/app/secrets/db_password.txt"
chmod 644 "$LAB/app/secrets/db_password.txt"
PW=$(cat "$LAB/app/secrets/db_password.txt")

step "1. Configuration: .env, env_file and shell variables"
rec published_port "$(dc config --format json | jq -r '.services.web.ports[0].published')"
rec db_image "$(dc config --format json | jq -r '.services.db.image')"
rec api_env_db_host "$(dc config --format json | jq -r '.services.api.environment.DB_HOST')"
rec shell_beats_dotenv "$(WEB_PORT=9999 dk compose --project-directory "$LAB/app" config --format json | jq -r '.services.web.ports[0].published')"
rec networks "$(dc config --format json | jq -r '.networks | keys | join(",")')"

step "2. Startup order with health checks: up --wait"
s=$(date +%s.%N)
dc up -d --build --wait >"$LAB/.up.log" 2>&1
e=$(date +%s.%N)
rec up_wait_seconds "$(printf '%.0f' "$(echo "$e - $s" | bc)")"
rec health_db "$(health ms-db-1)"; rec health_cache "$(health ms-cache-1)"; rec health_api "$(health ms-api-1)"
DB_T=$(started ms-db-1); API_T=$(started ms-api-1); WEB_T=$(started ms-web-1)
rec api_started_after_db_s "$(printf '%.1f' "$(echo "$API_T - $DB_T" | bc)")"
rec web_started_after_api_s "$(printf '%.1f' "$(echo "$WEB_T - $API_T" | bc)")"
rec api_startup_log "$(dc logs api 2>/dev/null | grep -o 'startup: database ready.*' | head -1)"

step "3. Without health checks: started is not ready"
dk compose --project-directory "$LAB/app" -f "$LAB/app/compose.race.yaml" up -d >/dev/null 2>&1
for _ in $(seq 40); do [ "$(dk inspect -f '{{.State.Status}}' ms-race-api-1)" = exited ] && break; sleep 0.25; done
rec race_api_status "$(dk inspect -f '{{.State.Status}}' ms-race-api-1)"
rec race_api_exit "$(dk inspect -f '{{.State.ExitCode}}' ms-race-api-1)"
rec race_api_error "$(dk logs ms-race-api-1 2>&1 | grep -o 'startup: cannot reach database.*' | sed 's/dial tcp [0-9.]*:/dial tcp <db-ip>:/' | head -1)"
sleep 4
rec race_db_ready_later "$(dk exec ms-race-db-1 pg_isready -U app -d app -q && echo yes || echo no)"
dk compose --project-directory "$LAB/app" -f "$LAB/app/compose.race.yaml" down -v >/dev/null 2>&1

step "4. Two networks: front and back"
rec web_resolves_api "$(dc exec -T web getent hosts api >/dev/null && echo yes || echo no)"
rec web_resolves_db "$(dc exec -T web getent hosts db >/dev/null && echo yes || echo no)"
rec api_resolves_db "$(dc exec -T api getent hosts db >/dev/null && echo yes || echo no)"
rec api_resolves_cache "$(dc exec -T api getent hosts cache >/dev/null && echo yes || echo no)"
rec db_default_routes "$(dc exec -T db ip route | grep -c '^default' || true)"
rec api_default_routes "$(dc exec -T api ip route | grep -c '^default' || true)"
rec published_services "$(for c in ms-web-1 ms-api-1 ms-db-1 ms-cache-1; do [ -n "$(dk port $c)" ] && echo $c; done | paste -sd, -)"

step "5. Database is the truth, Redis is a cache"
rec first_request "$(hit | sed 's/served by [0-9a-f]*/served by <container>/')"
for _ in 1 2 3; do hit >/dev/null; done
rec fifth_request "$(hit | grep -o 'visits=[0-9]* (cache [a-z]*)')"
rec db_rows "$(dc exec -T db psql -U app -d app -tAc 'select count(*) from visits')"
rec redis_value "$(dc exec -T cache redis-cli GET ms:visits)"
dc restart cache >/dev/null 2>&1
for _ in $(seq 40); do [ "$(health ms-cache-1)" = healthy ] && break; sleep 0.25; done
rec after_cache_restart "$(hit | grep -o 'visits=[0-9]* (cache [a-z]*)')"

step "6. Failures: a soft dependency and a hard one"
dc stop cache >/dev/null 2>&1
rec cache_down_http "$(code)"
rec cache_down_response "$(hit | grep -o 'visits=[0-9]* (cache [a-z]*)')"
rec cache_down_api_health "$(health ms-api-1)"
dc start cache >/dev/null 2>&1
dc stop db >/dev/null 2>&1
s=$(date +%s.%N)
for _ in $(seq 80); do [ "$(health ms-api-1)" = unhealthy ] && break; sleep 0.25; done
e=$(date +%s.%N)
rec db_down_http "$(code)"
rec db_down_api_health "$(health ms-api-1)"
rec unhealthy_after_s "$(printf '%.0f' "$(echo "$e - $s" | bc)")"
rec api_restarts_while_unhealthy "$(dk inspect -f '{{.RestartCount}}' ms-api-1)"
dc start db >/dev/null 2>&1
s=$(date +%s.%N)
for _ in $(seq 120); do [ "$(health ms-api-1)" = healthy ] && break; sleep 0.25; done
e=$(date +%s.%N)
rec recovered_after_s "$(printf '%.0f' "$(echo "$e - $s" | bc)")"
rec after_recovery_http "$(code)"
rec rows_kept "$(dc exec -T db psql -U app -d app -tAc 'select count(*) from visits')"

step "7. The password stays out of the environment"
rec password_in_db_inspect "$(dk inspect ms-db-1 | grep -c "$PW" || true)"
rec password_in_api_inspect "$(dk inspect ms-api-1 | grep -c "$PW" || true)"
rec secret_mounted_at "$(dc exec -T api ls /run/secrets)"

step "8. Clean shutdown"
dc down -v >/dev/null 2>&1
rec after_down_containers "$(dk ps -a --filter label=com.docker.compose.project=ms -q | wc -l)"
rec after_down_volumes "$(dk volume ls --filter label=com.docker.compose.project=ms -q | wc -l)"

echo
echo "Results saved to $OUT. Run ./verify.sh next."
