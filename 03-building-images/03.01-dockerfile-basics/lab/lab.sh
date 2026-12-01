#!/usr/bin/env bash
# Lesson 03.01 lab: Dockerfile basics.
# Builds small images named dfb-*:1 from alpine:latest and nginx:alpine, and runs
# containers named dfb-*. The only published port is 127.0.0.1:8098.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
ST=$LAB/steps
OUT=$LAB/results.txt
PORT=${DFB_PORT:-8098}
: > "$OUT"
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
build() { # build <tag> <dir> [dockerfile] [extra args...]  -> prints build log to $LAB/build-<tag>.log
  local tag=$1 dir=$2 file=${3:-Dockerfile}; shift 3 2>/dev/null || shift $#
  dk build --progress=plain -t "dfb-$tag:1" -f "$dir/$file" "$@" "$dir" > "$LAB/build-$tag.log" 2>&1
}
warns() { grep -o 'WARN: [A-Za-z]*' "$LAB/build-$1.log" | sort -u | cut -d' ' -f2 | paste -sd, - || true; }
stoptime() { # run detached, stop, print "seconds exit_code"
  local name=$1; shift
  dk rm -f "$name" >/dev/null 2>&1 || true
  dk run -d --name "$name" "$@" >/dev/null
  sleep 1.5
  local s e; s=$(date +%s%N); dk stop "$name" >/dev/null; e=$(date +%s%N)
  printf '%.1f %s' "$(echo "($e - $s) / 1000000000" | bc -l)" "$(dk inspect -f '{{.State.ExitCode}}' "$name")"
}

for img in alpine:latest nginx:alpine; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then
    dk pull "$img" && touch "$LAB/.pulled-${img//[:\/]/_}"
  fi
done
command -v bc >/dev/null || { echo "bc is missing: sudo apt install bc"; exit 1; }

step "1. FROM and CMD: the smallest useful image"
build hello "$ST/01-hello"
rec hello_output "$(dk run --rm dfb-hello:1)"
rec hello_cmd "$(dk image inspect dfb-hello:1 --format '{{json .Config.Cmd}}')"
rec hello_label "$(dk image inspect dfb-hello:1 --format '{{index .Config.Labels "lesson"}}')"
rec hello_same_layers_as_alpine "$([ "$(dk image inspect dfb-hello:1 --format '{{json .RootFS.Layers}}')" = "$(dk image inspect alpine:latest --format '{{json .RootFS.Layers}}')" ] && echo yes || echo no)"

step "2. RUN happens at build time, CMD at run time"
build buildrun "$ST/02-build-vs-run"
r1=$(dk run --rm dfb-buildrun:1); sleep 2; r2=$(dk run --rm dfb-buildrun:1)
echo "   $r1"; echo "   $r2"
rec buildrun_built_same "$([ "${r1%%,*}" = "${r2%%,*}" ] && echo yes || echo no)"
rec buildrun_run_differs "$([ "$r1" != "$r2" ] && echo yes || echo no)"
rec buildrun_layers "$(( $(dk image inspect dfb-buildrun:1 --format '{{len .RootFS.Layers}}') - $(dk image inspect alpine:latest --format '{{len .RootFS.Layers}}') ))"

step "3. WORKDIR and COPY"
build workdir "$ST/03-workdir-copy"
out=$(dk run --rm dfb-workdir:1)
echo "$out" | sed 's/^/   /'
rec workdir_pwd "$(echo "$out" | sed -n 's/^pwd=//p')"
rec workdir_files "$(echo "$out" | grep '^/app/' | paste -sd, -)"
rec workdir_image "$(dk image inspect dfb-workdir:1 --format '{{.Config.WorkingDir}}')"

step "4. ENV is saved in the image, ARG is not"
build envarg "$ST/04-env-arg" Dockerfile --build-arg BUILD_COLOR=green
out=$(dk run --rm dfb-envarg:1)
echo "$out" | sed 's/^/   /'
rec env_runtime "$(echo "$out" | head -1)"
rec env_build_file "$(echo "$out" | tail -1)"
rec env_override "$(dk run --rm -e APP_MODE=development dfb-envarg:1 | head -1)"
rec env_in_image "$(dk image inspect dfb-envarg:1 --format '{{json .Config.Env}}' | grep -o 'APP_MODE=[a-z]*')"
rec arg_in_history "$(dk history --no-trunc dfb-envarg:1 | grep -c 'BUILD_COLOR=green' || true)"

step "5. Shell form vs exec form"
build varshell "$ST/05-shell-vs-exec" Dockerfile.var-shell
build varexec "$ST/05-shell-vs-exec" Dockerfile.var-exec
rec form_var_shell "$(dk run --rm dfb-varshell:1)"
rec form_var_exec "$(dk run --rm dfb-varexec:1)"
rec form_var_shell_stored "$(dk image inspect dfb-varshell:1 --format '{{json .Config.Cmd}}')"
rec form_var_shell_warning "$(warns varshell)"
build appexec "$ST/05-shell-vs-exec" Dockerfile.app-exec
build appshelland "$ST/05-shell-vs-exec" Dockerfile.app-shell-and
build sleepexec "$ST/05-shell-vs-exec" Dockerfile.sleep-exec
dk rm -f dfb-pid >/dev/null 2>&1 || true
dk run -d --name dfb-pid dfb-appshelland:1 >/dev/null; sleep 1
rec pid1_shell_and "$(dk exec dfb-pid ps -o pid,args | awk '$1==1{$1=""; print substr($0,2)}')"
dk rm -f dfb-pid >/dev/null
read -r t c <<< "$(stoptime dfb-stop-appexec dfb-appexec:1)";       rec stop_app_exec "${t}s exit=$c"
rec stop_app_exec_log "$(dk logs dfb-stop-appexec 2>&1 | tail -1)"
read -r t c <<< "$(stoptime dfb-stop-shelland dfb-appshelland:1)";  rec stop_app_shell_and "${t}s exit=$c"
read -r t c <<< "$(stoptime dfb-stop-sleep dfb-sleepexec:1)";       rec stop_sleep_exec "${t}s exit=$c"
read -r t c <<< "$(stoptime dfb-stop-init --init dfb-sleepexec:1)"; rec stop_sleep_init "${t}s exit=$c"
dk rm -f dfb-stop-appexec dfb-stop-shelland dfb-stop-sleep dfb-stop-init >/dev/null
build quotes "$ST/05-shell-vs-exec" Dockerfile.single-quotes
rec quotes_stored "$(dk image inspect dfb-quotes:1 --format '{{json .Config.Cmd}}')"
set +e; qout=$(dk run --rm dfb-quotes:1 2>&1); qrc=$?; set -e
rec quotes_output "$qout"
rec quotes_exit "$qrc"
rec quotes_warning "$(warns quotes)"

step "6. ENTRYPOINT and CMD together"
build greet "$ST/06-entrypoint-cmd" Dockerfile.exec
build greetshell "$ST/06-entrypoint-cmd" Dockerfile.shell
build reset "$ST/06-entrypoint-cmd" Dockerfile.reset
rec ep_default "$(dk run --rm dfb-greet:1)"
rec ep_with_arg "$(dk run --rm dfb-greet:1 Kubernetes)"
rec ep_override "$(dk run --rm --entrypoint uname dfb-greet:1 -m)"
rec ep_shell_default "$(dk run --rm dfb-greetshell:1)"
rec ep_shell_with_arg "$(dk run --rm dfb-greetshell:1 Kubernetes)"
rec ep_shell_stored "$(dk image inspect dfb-greetshell:1 --format '{{json .Config.Entrypoint}} {{json .Config.Cmd}}')"
rec nginx_entrypoint "$(dk image inspect nginx:alpine --format '{{json .Config.Entrypoint}} {{json .Config.Cmd}}')"
rec reset_cmd "$(dk image inspect dfb-reset:1 --format '{{json .Config.Entrypoint}} {{json .Config.Cmd}}')"

step "7. COPY vs ADD with a tar archive"
tar -C "$ST/07-copy-vs-add" -czf "$ST/07-copy-vs-add/site.tar.gz" site
build copyadd "$ST/07-copy-vs-add"
out=$(dk run --rm dfb-copyadd:1)
echo "$out" | sed 's/^/   /'
rec copy_result "$(echo "$out" | sed -n '/^copy:/,/^add:/p' | grep '^/copy/' | paste -sd, -)"
rec add_result "$(echo "$out" | sed -n '/^add:/,$p' | grep '^/add/' | paste -sd, -)"

step "8. USER: don't run as root"
build user "$ST/08-user"
out=$(dk run --rm dfb-user:1)
echo "$out" | sed 's/^/   /'
rec user_id "$(echo "$out" | head -1 | cut -d' ' -f1-2)"
rec user_home_write "$(echo "$out" | sed -n 2p)"
rec user_etc_write "$(echo "$out" | sed -n 3p | sed 's/^touch: //')"
rec root_default "$(dk run --rm alpine:latest id -u)"

step "9. A real image: nginx serving your own page"
build web "$ST/09-web"
dk rm -f dfb-web-noport dfb-web >/dev/null 2>&1 || true
dk run -d --name dfb-web-noport dfb-web:1 >/dev/null
rec web_exposed "$(dk image inspect dfb-web:1 --format '{{json .Config.ExposedPorts}}')"
rec web_noport_published "$(dk port dfb-web-noport | wc -l)"
dk rm -f dfb-web-noport >/dev/null
dk run -d --name dfb-web -p "127.0.0.1:$PORT:80" dfb-web:1 >/dev/null
for _ in $(seq 30); do curl -s "http://127.0.0.1:$PORT/" >/dev/null && break; sleep 0.2; done
rec web_published "$(dk port dfb-web)"
rec web_title "$(curl -s "http://127.0.0.1:$PORT/" | grep -o '<h1>[^<]*</h1>' | sed 's/<[^>]*>//g')"
rec web_stopsignal "$(dk image inspect dfb-web:1 --format '{{.Config.StopSignal}}')"
s=$(date +%s%N); dk stop dfb-web >/dev/null; e=$(date +%s%N)
rec web_stop "$(printf '%.1f' "$(echo "($e - $s) / 1000000000" | bc -l)")s exit=$(dk inspect -f '{{.State.ExitCode}}' dfb-web)"
dk rm dfb-web >/dev/null
rec web_size_mb "$(dk image inspect dfb-web:1 --format '{{.Size}}' | awk '{printf "%.1f", $1/1000000}')"

echo
echo "Images built: $(dk images --format '{{.Repository}}' | grep -c '^dfb-')"
rec images_built "$(dk images --format '{{.Repository}}' | grep -c '^dfb-')"
echo "Results saved to $OUT. Run ./verify.sh next."
