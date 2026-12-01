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
check dev_port 8160 "compose.override.yaml is merged automatically (port)"
check dev_log_level debug "...and overrides LOG_LEVEL"
check base_only_ports 0 "with -f compose.yaml only, nothing is published"
check base_only_log_level info "...and the base LOG_LEVEL applies"
check prod_port 8161 "-f base -f prod merges the production file"
check prod_restart always "...with restart: always"
check prod_read_only true "...and a read-only api"
check default_services "api,web" "profiled services are hidden by default"
check debug_profile_services "api,debug,web" "--profile debug adds the debug service"
check running_after_up "api,web" "up starts only services without a profile"
check smoke_output "smoke test passed" "run --rm smoke runs the smoke test"
check running_after_smoke "api,web" "the smoke container is gone afterwards"
check watch_started yes "docker compose watch is running"
check sync_visible "Version: two" "a static file change is synced"
awk -v a="$(v sync_seconds)" 'BEGIN{exit !(a<5)}' && ok "...within seconds" || no "sync time" "$(v sync_seconds)"
check sync_web_recreated no "...without recreating web"
check ignored_file_synced 0 "an ignored file is not synced"
check rebuild_visible "api v2" "a code change rebuilds the api"
check rebuild_api_recreated yes "...and recreates the api container"
check rebuild_web_recreated no "...but leaves web alone"
check old_image_kept yes "--prune=false keeps the old image (cleanup removes it)"
check prod_response "api v1 | log level info" "the prod project runs the committed code at info level"
check prod_api_rootfs_read_only true "the prod api has a read-only root filesystem"
check prod_api_restart_policy always "the prod api has restart: always"
check dev_response "api v2 | log level debug" "the dev project runs the edited code at debug level"
check projects_running "dw,dw-prod" "two projects from the same files, side by side"
check containers_left 0 "down removes everything"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
