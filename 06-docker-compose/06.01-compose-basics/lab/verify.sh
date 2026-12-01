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
check config_services "api,web" "compose config lists both services"
check config_project cb "project name comes from the top-level name:"
check config_default_network default "a default network is added automatically"
check containers "cb-api-1,cb-web-1" "containers are named project-service-number"
check network cb_default "network cb_default was created"
check volume cb_api-data "volume cb_api-data was created"
check image_built 1 "the api image was built from its Dockerfile"
v first_response | grep -q '^hello from compose | served by <container> | request #' && ok "the request flows web -> api" || no "response" "$(v first_response)"
check ps_services "api:running,web:running" "compose ps shows both running"
check api_resolves_from_web yes "the service name api resolves from web"
check api_published_ports 0 "the api publishes no ports"
check api_replicas 3 "--scale api=3 runs three replicas"
check distinct_servers_12 3 "requests reach all three replicas"
check web_recreated no "changing api's config left web alone"
check api_recreated yes "...and recreated api"
check response_after_change "hello again" "the new configuration is live"
check after_down_containers 0 "down removes the containers"
check after_down_network 0 "down removes the network"
check after_down_volume 1 "down keeps the named volume"
v counter_survived_down | grep -q '^yes' && ok "data survived down/up" || no "counter" "$(v counter_survived_down)"
check after_down_v_volume 0 "down -v removes the volume"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
