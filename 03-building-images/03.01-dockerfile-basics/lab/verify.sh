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
secs() { v "$1" | sed 's/s .*//'; }
check hello_output "Hello from my first image" "FROM + CMD image prints its message"
check hello_same_layers_as_alpine yes "CMD and LABEL add metadata, not layers"
check buildrun_built_same yes "RUN output is frozen at build time"
check buildrun_run_differs yes "CMD runs again in every container"
check workdir_pwd /app/config "relative WORKDIR builds on the previous one"
check workdir_files "/app/config/app.conf,/app/greeting.txt" "COPY to . lands in the WORKDIR"
check env_runtime "APP_MODE=production BUILD_COLOR=<unset>" "ENV reaches the container, ARG does not"
check env_build_file "color at build time: green" "--build-arg changed the build-time value"
check env_override "APP_MODE=development BUILD_COLOR=<unset>" "docker run -e overrides ENV"
[ "$(v arg_in_history)" -ge 1 ] 2>/dev/null && ok "the build-arg value is visible in docker history" || no "build-arg visible in history" "$(v arg_in_history)"
check form_var_shell "shell form: my home is /root" "shell form expands \$HOME"
check form_var_exec 'exec form: my home is $HOME' "exec form does not"
awk -v t="$(secs stop_app_exec)" 'BEGIN{exit !(t<3)}' && check stop_app_exec_log "got SIGTERM, shutting down cleanly" "exec form: the app got SIGTERM and stopped fast" || no "exec form stop" "$(v stop_app_exec)"
v stop_app_shell_and | grep -q 'exit=137' && awk -v t="$(secs stop_app_shell_and)" 'BEGIN{exit !(t>=9)}' && ok "shell form with &&: sh is PID 1, app killed after the grace period (137)" || no "shell && stop" "$(v stop_app_shell_and)"
v stop_sleep_exec | grep -q 'exit=137' && ok "sleep as PID 1 ignores SIGTERM: killed (137)" || no "sleep stop" "$(v stop_sleep_exec)"
v stop_sleep_init | grep -q 'exit=143' && ok "--init forwards SIGTERM: exit 143" || no "--init stop" "$(v stop_sleep_init)"
check quotes_exit 127 "single-quoted CMD became shell form and failed (127)"
check quotes_warning JSONArgsRecommended "BuildKit warned: JSONArgsRecommended"
check ep_with_arg "Hello, Kubernetes" "docker run arguments replace CMD after ENTRYPOINT"
check ep_override x86_64 "--entrypoint replaces ENTRYPOINT"
check ep_shell_with_arg "Hello," "shell-form ENTRYPOINT ignores arguments"
check reset_cmd '["/docker-entrypoint.sh"] null' "setting ENTRYPOINT reset the inherited CMD"
check copy_result /copy/site.tar.gz "COPY keeps the archive"
check add_result "/add/site,/add/site/index.html" "ADD extracts the archive"
check user_id "uid=10001(app) gid=10001(app)" "USER switches to a non-root user"
check user_etc_write "/etc/test: Permission denied" "the non-root user cannot write to /etc"
check web_noport_published 0 "EXPOSE alone publishes nothing"
check web_published "80/tcp -> 127.0.0.1:8098" "-p publishes on 127.0.0.1 only"
check web_title "Built from my own Dockerfile" "nginx serves the copied page"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
