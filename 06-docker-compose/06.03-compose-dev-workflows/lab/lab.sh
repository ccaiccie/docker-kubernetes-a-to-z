#!/usr/bin/env bash
# Lesson 06.03 lab: Compose for development: override files, profiles, watch.
# Projects "dw" and "dw-prod". Publishes 127.0.0.1:8160 and 127.0.0.1:8161.
# Builds dw-web and dw-api. Watch runs with --prune=false (nothing is pruned).
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
OUT=$LAB/results.txt
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
dc() { dk compose --project-directory "$LAB/app" "$@"; }
cfg() { dc "$@" config --format json; }
now() { date +%s.%N; }
secs() { printf '%.1f' "$(echo "$2 - $1" | bc)"; }
restore() {
  sed -i 's/Version: two/Version: one/' "$LAB/app/web/site/index.html"
  sed -i 's/^const version = "v2"$/const version = "v1"/' "$LAB/app/api/main.go"
  sed -i '/^Edited during the lab\.$/d' "$LAB/app/web/site/NOTES.md"
}
WATCH_PID=""
finish() { [ -n "$WATCH_PID" ] && kill -TERM -- "-$WATCH_PID" 2>/dev/null || true; restore; }
trap finish EXIT

for img in nginx:alpine golang:alpine alpine:latest; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull "$img" && touch "$LAB/.pulled-${img//[:\/]/_}"; fi
done
"$LAB/cleanup.sh" --keep-image >/dev/null 2>&1 || true
restore
: > "$OUT"

step "1. One base file, merged with an override file"
rec dev_port "$(cfg | jq -r '.services.web.ports[0].published')"
rec dev_log_level "$(cfg | jq -r '.services.api.environment.LOG_LEVEL')"
rec base_only_ports "$(cfg -f "$LAB/app/compose.yaml" | jq -r '.services.web.ports // [] | length')"
rec base_only_log_level "$(cfg -f "$LAB/app/compose.yaml" | jq -r '.services.api.environment.LOG_LEVEL')"
P=(-f "$LAB/app/compose.yaml" -f "$LAB/app/compose.prod.yaml")
rec prod_port "$(cfg "${P[@]}" | jq -r '.services.web.ports[0].published')"
rec prod_restart "$(cfg "${P[@]}" | jq -r '.services.api.restart')"
rec prod_read_only "$(cfg "${P[@]}" | jq -r '.services.api.read_only')"
rec prod_log_level "$(cfg "${P[@]}" | jq -r '.services.api.environment.LOG_LEVEL')"

step "2. Profiles: services that start only when asked"
rec default_services "$(dc config --services | sort | paste -sd, -)"
rec debug_profile_services "$(dc --profile debug config --services | sort | paste -sd, -)"
s=$(now); dc up -d --build >"$LAB/.up.log" 2>&1; e=$(now)
rec up_seconds "$(printf '%.0f' "$(echo "$e - $s" | bc)")"
rec running_after_up "$(dc ps --format '{{.Service}}' | sort | paste -sd, -)"
for _ in $(seq 40); do curl -s -m 2 http://127.0.0.1:8160/api/ | grep -q '^api ' && break; sleep 0.25; done
rec smoke_output "$(dc --profile test run --rm smoke 2>/dev/null | tail -1)"
rec running_after_smoke "$(dc ps --format '{{.Service}}' | sort | paste -sd, -)"

step "3. docker compose watch"
WCMD="docker compose --project-directory $(printf '%q' "$LAB/app") watch --no-up --prune=false"
if [ "$DIRECT" = 1 ]; then setsid sh -c "$WCMD" >"$LAB/.watch.log" 2>&1 & else setsid sg docker -c "$WCMD" >"$LAB/.watch.log" 2>&1 & fi
WATCH_PID=$!
for _ in $(seq 80); do grep -qi 'watch enabled' "$LAB/.watch.log" && break; sleep 0.25; done
rec watch_started "$(grep -qi 'watch enabled' "$LAB/.watch.log" && echo yes || echo no)"
sleep 1

# 3a. sync: a static file is copied into the running container
WEB_ID=$(dk inspect -f '{{.Id}}' dw-web-1)
s=$(now); sed -i 's/Version: one/Version: two/' "$LAB/app/web/site/index.html"
for _ in $(seq 120); do curl -s -m 2 http://127.0.0.1:8160/ | grep -q 'Version: two' && break; sleep 0.1; done; e=$(now)
rec sync_visible "$(curl -s http://127.0.0.1:8160/ | grep -o 'Version: [a-z]*')"
rec sync_seconds "$(secs "$s" "$e")"
rec sync_web_recreated "$( [ "$(dk inspect -f '{{.Id}}' dw-web-1)" = "$WEB_ID" ] && echo no || echo yes)"

# 3b. an ignored file is not synced
echo "Edited during the lab." >> "$LAB/app/web/site/NOTES.md"; sleep 3
rec ignored_file_synced "$(dc exec -T web grep -c 'Edited during the lab' /usr/share/nginx/html/NOTES.md 2>/dev/null || true)"

# 3c. rebuild: a code change rebuilds the image and recreates the container
API_ID=$(dk inspect -f '{{.Id}}' dw-api-1); OLD_IMG=$(dk image inspect -f '{{.Id}}' dw-api)
echo "$OLD_IMG" > "$LAB/.old-api-image"
s=$(now); sed -i 's/^const version = "v1"$/const version = "v2"/' "$LAB/app/api/main.go"
for _ in $(seq 600); do curl -s -m 2 http://127.0.0.1:8160/api/ | grep -q '^api v2' && break; sleep 0.2; done; e=$(now)
rec rebuild_visible "$(curl -s http://127.0.0.1:8160/api/ | cut -d'|' -f1 | sed 's/ $//')"
rec rebuild_seconds "$(secs "$s" "$e")"
rec rebuild_api_recreated "$( [ "$(dk inspect -f '{{.Id}}' dw-api-1)" = "$API_ID" ] && echo no || echo yes)"
rec rebuild_web_recreated "$( [ "$(dk inspect -f '{{.Id}}' dw-web-1)" = "$WEB_ID" ] && echo no || echo yes)"
rec old_image_kept "$(dk image inspect "$OLD_IMG" >/dev/null 2>&1 && echo yes || echo no)"
kill -TERM -- "-$WATCH_PID" 2>/dev/null || true; wait "$WATCH_PID" 2>/dev/null || true; WATCH_PID=""
restore

step "4. The production combination, side by side"
dk compose --project-directory "$LAB/app" -p dw-prod "${P[@]}" up -d --build >/dev/null 2>&1
for _ in $(seq 40); do curl -s -m 2 http://127.0.0.1:8161/api/ | grep -q '^api ' && break; sleep 0.25; done
rec prod_response "$(curl -s http://127.0.0.1:8161/api/ | cut -d'|' -f1-2 | sed 's/ $//')"
rec prod_api_rootfs_read_only "$(dk inspect -f '{{.HostConfig.ReadonlyRootfs}}' dw-prod-api-1)"
rec prod_api_restart_policy "$(dk inspect -f '{{.HostConfig.RestartPolicy.Name}}' dw-prod-api-1)"
rec dev_response "$(curl -s http://127.0.0.1:8160/api/ | cut -d'|' -f1-2 | sed 's/ $//')"
rec projects_running "$(dk ps --filter label=com.docker.compose.project --format '{{.Label "com.docker.compose.project"}}' | grep -E '^dw(-prod)?$' | sort -u | paste -sd, -)"
dk compose --project-directory "$LAB/app" -p dw-prod "${P[@]}" down >/dev/null 2>&1

step "5. Clean up the running projects"
dc --profile debug --profile test down --remove-orphans >/dev/null 2>&1
rec containers_left "$(dk ps -a --filter label=com.docker.compose.project=dw -q | wc -l)"

echo
echo "Results saved to $OUT. Run ./verify.sh next."
