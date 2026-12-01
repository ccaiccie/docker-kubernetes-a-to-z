#!/usr/bin/env bash
# Lesson 06.01 lab: Compose basics. Project name "cb" (set in compose.yaml).
# Publishes 127.0.0.1:8140. Builds one image (cb-api) from app/api.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
OUT=$LAB/results.txt
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dc() { if docker info >/dev/null 2>&1; then docker compose --project-directory "$LAB/app" "$@"; else sg docker -c "docker compose --project-directory $(printf '%q' "$LAB/app") $(printf '%q ' "$@")"; fi; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
hit() { curl -s http://127.0.0.1:8140/; }

for img in nginx:alpine golang:alpine alpine:latest; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull "$img" && touch "$LAB/.pulled-${img//[:\/]/_}"; fi
done
"$LAB/cleanup.sh" --keep-image >/dev/null 2>&1 || true
: > "$OUT"; cp "$LAB/app/compose.yaml" "$LAB/.compose.yaml.orig"

step "1. One file describes the application"
rec config_services "$(dc config --services | sort | paste -sd, -)"
rec config_volumes "$(dc config --volumes | paste -sd, -)"
rec config_project "$(dc config --format json | jq -r .name)"
rec config_default_network "$(dc config --format json | jq -r '.networks | keys | join(",")')"

step "2. docker compose up"
s=$(date +%s); dc up -d --build >"$LAB/.up.log" 2>&1; e=$(date +%s)
rec up_seconds "$((e - s))"
rec containers "$(dk ps --filter label=com.docker.compose.project=cb --format '{{.Names}}' | sort | paste -sd, -)"
rec network "$(dk network ls --filter label=com.docker.compose.project=cb --format '{{.Name}}')"
rec volume "$(dk volume ls --filter label=com.docker.compose.project=cb --format '{{.Name}}')"
rec image_built "$(dk images --format '{{.Repository}}' | grep -cx cb-api)"
for _ in $(seq 40); do hit | grep -q 'served by' && break; sleep 0.25; done
rec first_response "$(hit | sed 's/served by [0-9a-f]*/served by <container>/')"
rec ps_services "$(dc ps --format '{{.Service}}:{{.State}}' | sort | paste -sd, -)"
rec api_logs_have_gets "$(dc logs api 2>/dev/null | grep -c 'GET /')"

step "3. Service names are DNS names"
API_IP=$(dk inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' cb-api-1)
rec api_resolves_from_web "$( [ "$(dc exec -T web getent hosts api | awk '{print $1}' | head -1)" = "$API_IP" ] && echo yes || echo no)"
rec api_published_ports "$(dk port cb-api-1 | wc -l)"

step "4. Scale a service"
dc up -d --scale api=3 >/dev/null 2>&1; sleep 4
rec api_replicas "$(dc ps api --format '{{.Name}}' | wc -l)"
rec distinct_servers_12 "$(for _ in $(seq 12); do hit; done | grep -o 'served by [0-9a-f]*' | sort -u | wc -l)"
rec shared_counter_continues "$(hit | grep -o 'request #[0-9]*')"
dc up -d --scale api=1 >/dev/null 2>&1

step "5. Change the file, run up again: only what changed is recreated"
WEB_ID=$(dk inspect -f '{{.Id}}' cb-web-1); API_ID=$(dk inspect -f '{{.Id}}' cb-api-1)
sed -i 's/GREETING: hello from compose/GREETING: hello again/' "$LAB/app/compose.yaml"
dc up -d >/dev/null 2>&1; sleep 2
rec web_recreated "$( [ "$(dk inspect -f '{{.Id}}' cb-web-1)" = "$WEB_ID" ] && echo no || echo yes)"
rec api_recreated "$( [ "$(dk inspect -f '{{.Id}}' cb-api-1)" = "$API_ID" ] && echo no || echo yes)"
for _ in $(seq 40); do hit | grep -q 'hello again' && break; sleep 0.25; done
rec response_after_change "$(hit | cut -d'|' -f1 | sed 's/ $//')"
cp "$LAB/.compose.yaml.orig" "$LAB/app/compose.yaml"

step "6. down keeps volumes, down -v removes them"
BEFORE=$(hit | grep -o '#[0-9]*' | tr -d '#')
dc down >/dev/null 2>&1
rec after_down_containers "$(dk ps -a --filter label=com.docker.compose.project=cb -q | wc -l)"
rec after_down_network "$(dk network ls --filter label=com.docker.compose.project=cb -q | wc -l)"
rec after_down_volume "$(dk volume ls --filter label=com.docker.compose.project=cb -q | wc -l)"
dc up -d >/dev/null 2>&1
for _ in $(seq 40); do hit >/dev/null 2>&1 && break; sleep 0.25; done
AFTER=$(hit | grep -o '#[0-9]*' | tr -d '#')
rec counter_survived_down "$( [ "$AFTER" -gt "$BEFORE" ] && echo "yes ($BEFORE -> $AFTER)" || echo "no ($BEFORE -> $AFTER)")"
dc down -v >/dev/null 2>&1
rec after_down_v_volume "$(dk volume ls --filter label=com.docker.compose.project=cb -q | wc -l)"

echo
echo "Results saved to $OUT. Run ./verify.sh next."
