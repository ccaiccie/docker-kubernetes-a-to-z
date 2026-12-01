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
ge1() { if [ "$(v "$1")" -ge 1 ] 2>/dev/null; then ok "$2"; else no "$2" "$(v "$1")"; fi; }
ge1 env_in_inspect "ENV: the token is in docker image inspect"
check env_in_every_container 1 "...and in every container's environment"
ge1 env_saved_files_with_token "...and in the saved image files"
ge1 arg_in_history "a build arg used by RUN is in docker history"
check arg_history_line "RUN |1 TOKEN=lab-token-" "...on the RUN line"
check rm_file_in_final_fs no "a file deleted in a later layer is gone from the final filesystem"
check rm_saved_files_with_token 1 "...but still inside one layer tarball"
check ctx_without_dockerignore ".env,app.sh" "COPY . copies .env into the image"
check ctx_with_dockerignore ".dockerignore,app.sh" ".dockerignore keeps .env out"
check ctx2_saved_files_with_token 0 "...and the token is nowhere in that image"
check secret_build_info "token available during build: yes" "a build secret is available during RUN"
check secret_file_in_image no "...not left in the image"
check secret_in_history 0 "...not in the history"
check secret_saved_files_with_token 0 "...and not in any saved image file"
check secret_build_without_secret failed "the build fails if the secret is missing"
check run_env_in_inspect 1 "-e puts the token in docker inspect"
check run_env_in_proc_environ 1 "...in /proc/1/environ"
check run_env_inherited_by_child 1 "...and in every child process"
check run_file_in_inspect 0 "a mounted secret file is not in docker inspect"
check run_file_readable_by_app yes "...but the app can read it"
check run_file_in_env 0 "...and it isn't in the environment"
check token_in_logs 1 "an app that prints its config leaks the token to docker logs"
check check_env_warnings 2 "docker build --check flags ARG TOKEN and ENV API_TOKEN"
check check_arg_warnings 1 "...and the ARG-only Dockerfile"
check check_secret_warnings 0 "...but not the build-secret Dockerfile"
check check_rm_warnings 0 "...and it can't see a secret copied in as a file"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
