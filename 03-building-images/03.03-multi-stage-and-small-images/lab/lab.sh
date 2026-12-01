#!/usr/bin/env bash
# Lesson 03.03 lab: multi-stage builds and small images.
# Builds images named mss-*:1 from golang:alpine, alpine:latest, scratch and
# gcr.io/distroless/static-debian13:nonroot. One container publishes 127.0.0.1:8099.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
APP=$LAB/app
OUT=$LAB/results.txt
PORT=${MSS_PORT:-8099}
: > "$OUT"; mkdir -p "$LAB/logs"
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
build() { # build <tag> [docker build args...] -> LOG
  local tag=$1; shift; LOG=$LAB/logs/$tag.log
  dk build --progress=plain -t "mss-$tag:1" "$@" "$APP" > "$LOG" 2>&1
}
mb() { dk image inspect "$1" --format '{{.Size}}' | awk '{printf "%.1f", $1/1000000}'; }
files() { local c; c=$(dk create "$1" 2>/dev/null); dk export "$c" | tar -t 2>/dev/null | grep -vc '/$'; dk rm "$c" >/dev/null; }
hasshell() { dk run --rm --entrypoint sh "$1" -c 'echo yes' 2>/dev/null || echo no; }

for img in golang:alpine alpine:latest gcr.io/distroless/static-debian13:nonroot; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull "$img" && touch "$LAB/.pulled-$(echo "$img" | tr ':/' '__')"; fi
done

step "1. Single-stage build: the toolchain ships with the app"
build single -f "$APP/Dockerfile.single"
rec single_mb "$(mb mss-single:1)"
rec golang_base_mb "$(mb golang:alpine)"
rec single_has_source "$(dk run --rm --entrypoint ls mss-single:1 /src | paste -sd, -)"
rec single_has_go "$(dk run --rm --entrypoint go mss-single:1 version)"
rec single_uid "$(dk run --rm mss-single:1 info | grep -o 'uid=[0-9]*')"

step "2. Multi-stage: build stage vs runtime stages"
build distroless
rec default_target_user "$(dk image inspect mss-distroless:1 --format '{{.Config.User}}')"
rec distroless_skipped_test "$(grep -c 'go test' "$LOG" || true)"
build alpine --target runtime-alpine
build scratch --target runtime-scratch
build build --target build
rec size_single_mb "$(mb mss-single:1)"
rec size_alpine_mb "$(mb mss-alpine:1)"
rec size_distroless_mb "$(mb mss-distroless:1)"
rec size_scratch_mb "$(mb mss-scratch:1)"
rec bin_debug_kb "$(dk run --rm --entrypoint stat mss-build:1 -c %s /out/server-debug | awk '{printf "%d", $1/1024}')"
rec bin_stripped_kb "$(dk run --rm --entrypoint stat mss-build:1 -c %s /out/server | awk '{printf "%d", $1/1024}')"
rec bin_static "$(dk run --rm --entrypoint sh mss-build:1 -c 'ldd /out/server 2>&1 | head -1')"

step "3. --target test: a stage that only runs when asked"
build test --target test --no-cache-filter test
rec test_result "$(grep -oE -- '--- (PASS|FAIL): TestInfoMentionsUID' "$LOG" | head -1)"

step "4. What's inside each runtime image"
for t in single alpine distroless scratch; do
  rec "files_$t" "$(files mss-$t:1)"
  rec "shell_$t" "$(hasshell mss-$t:1)"
done
rec source_in_distroless "$(c=$(dk create mss-distroless:1); dk export "$c" | tar -t | grep -c '\.go$' || true; dk rm "$c" >/dev/null)"

step "5. What scratch is missing"
for t in alpine distroless scratch; do
  rec "info_$t" "$(dk run --rm mss-$t:1 info | sed 's/^hello from [^,]*, //')"
done

step "6. Run the distroless image and debug it without a shell"
dk rm -f mss-web >/dev/null 2>&1 || true
dk run -d --name mss-web -p "127.0.0.1:$PORT:8080" mss-distroless:1 >/dev/null
for _ in $(seq 30); do curl -s "http://127.0.0.1:$PORT/healthz" >/dev/null && break; sleep 0.2; done
rec web_reply "$(curl -s "http://127.0.0.1:$PORT/" | cut -d, -f1-2)"
set +e; ex=$(dk exec mss-web sh -c 'echo hi' 2>&1); set -e
rec exec_sh_error "$(echo "$ex" | grep -o 'exec: "sh": executable file not found in $PATH' | head -1)"
rec debug_ps "$(dk run --rm --pid=container:mss-web alpine:latest ps -o pid,user,args | awk 'NR==2{print $1, $2, $3}')"
rec debug_wget "$(dk run --rm --network=container:mss-web alpine:latest wget -qO- http://127.0.0.1:8080/healthz)"
dk rm -f mss-web >/dev/null

step "7. Rebuild after a code change"
cp -r "$APP" "$LAB/work-app"; trap 'rm -rf "$LAB/work-app"' EXIT
sed -i 's/hello from/hi from/' "$LAB/work-app/main.go"
echo "// edited by lab run $(date +%s%N)" >> "$LAB/work-app/main.go"
dk build -q -t mss-distroless:edit "$LAB/work-app" >/dev/null 2>&1
rec rebuild_reply "$(dk run --rm mss-distroless:edit info | cut -d' ' -f1-2)"

echo
rec images_built "$(dk images --format '{{.Repository}}' | grep -c '^mss-')"
echo "Results saved to $OUT. Run ./verify.sh next."
