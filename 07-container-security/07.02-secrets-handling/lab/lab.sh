#!/usr/bin/env bash
# Lesson 07.02 lab: how secrets leak, and how not to leak them.
# Uses a random, lab-only token. Containers and images are named sec-*; every image
# the lab builds carries the label course.lab=sec. Publishes no ports.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; DF=$LAB/dockerfiles
OUT=$LAB/results.txt
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
build() { local tag=$1 file=$2 ctx=$3; shift 3; dk build -q --label course.lab=sec -t "$tag" -f "$DF/$file" "$@" "$ctx" >/dev/null; }
# Count the files in "docker save" output (layer tarballs and JSON metadata) that contain the token.
in_layers() { local d; d=$(mktemp -d "$W/save.XXXX"); dk save "$1" | tar -x -C "$d"; local n=0 f
  for f in $(find "$d" -type f); do
    if gzip -t "$f" 2>/dev/null; then zcat "$f" | grep -aq "$TOKEN" && n=$((n+1)) || true
    else grep -aq "$TOKEN" "$f" && n=$((n+1)) || true; fi
  done; rm -rf "$d"; echo "$n"; }
yesno() { if "$@"; then echo yes; else echo no; fi; }

if ! dk image inspect alpine:latest >/dev/null 2>&1; then dk pull alpine:latest && touch "$LAB/.pulled-alpine_latest"; fi
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
TOKEN="lab-token-$(head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n')"
printf '%s' "$TOKEN" > "$W/token.txt"; chmod 644 "$W/token.txt"

step "1. ENV: the secret is part of the image"
build sec-env:1 Dockerfile.env "$DF" --build-arg TOKEN="$TOKEN"
rec env_in_inspect "$(dk image inspect sec-env:1 | grep -c "$TOKEN" || true)"
rec env_in_every_container "$(dk run --rm sec-env:1 sh -c 'env | grep -c API_TOKEN')"
rec env_saved_files_with_token "$(in_layers sec-env:1)"

step "2. A build argument used by RUN ends up in the history"
build sec-arg:1 Dockerfile.arg "$DF" --build-arg TOKEN="$TOKEN"
rec arg_in_history "$(dk history --no-trunc sec-arg:1 | grep -c "$TOKEN" || true)"
rec arg_history_line "$(dk history --no-trunc --format '{{.CreatedBy}}' sec-arg:1 | grep -m1 -o "RUN |1 TOKEN=[a-z]*-[a-z]*-" || true)"

step "3. Deleting a file in a later layer doesn't remove it"
mkdir -p "$W/rmctx"; cp "$W/token.txt" "$W/rmctx/token.txt"
build sec-rm:1 Dockerfile.rm "$W/rmctx"
rec rm_file_in_final_fs "$(yesno dk run --rm sec-rm:1 test -e /tmp/token.txt)"
rec rm_saved_files_with_token "$(in_layers sec-rm:1)"
rec rm_layer_count "$(dk image inspect -f '{{len .RootFS.Layers}}' sec-rm:1)"

step "4. The build context: COPY . copies .env too"
mkdir -p "$W/ctx"; cp -r "$DF/context/." "$W/ctx/"; printf 'API_TOKEN=%s\n' "$TOKEN" > "$W/ctx/.env"
build sec-ctx:1 Dockerfile.ctx "$W/ctx"
rec ctx_without_dockerignore "$(dk run --rm sec-ctx:1 sh -c 'ls -A /app | paste -sd, -')"
printf '.env\n*.pem\n.git\n' > "$W/ctx/.dockerignore"
build sec-ctx:2 Dockerfile.ctx "$W/ctx"
rec ctx_with_dockerignore "$(dk run --rm sec-ctx:2 sh -c 'ls -A /app | paste -sd, -')"
rec ctx2_saved_files_with_token "$(in_layers sec-ctx:2)"

step "5. The fix for builds: a build secret"
build sec-secret:1 Dockerfile.secret "$DF" --secret id=token,src="$W/token.txt"
rec secret_build_info "$(dk run --rm sec-secret:1 cat /build-info.txt)"
rec secret_file_in_image "$(yesno dk run --rm sec-secret:1 test -e /run/secrets/token)"
rec secret_in_history "$(dk history --no-trunc sec-secret:1 | grep -c "$TOKEN" || true)"
rec secret_saved_files_with_token "$(in_layers sec-secret:1)"
rec secret_build_without_secret "$(dk build -q --no-cache --label course.lab=sec -t sec-secret:nosecret -f "$DF/Dockerfile.secret" "$DF" >/dev/null 2>&1 && echo built || echo failed)"

step "6. At run time: -e versus a secret file"
dk run -d --name sec-run-env -e API_TOKEN="$TOKEN" alpine:latest sleep 300 >/dev/null
rec run_env_in_inspect "$(dk inspect sec-run-env | grep -c "$TOKEN" || true)"
rec run_env_in_proc_environ "$(dk exec sec-run-env sh -c 'tr "\0" "\n" < /proc/1/environ | grep -c ^API_TOKEN=')"
rec run_env_inherited_by_child "$(dk exec sec-run-env sh -c 'sh -c "env" | grep -c ^API_TOKEN=')"
dk run -d --name sec-run-file -v "$W/token.txt:/run/secrets/api_token:ro" alpine:latest sleep 300 >/dev/null
rec run_file_in_inspect "$(dk inspect sec-run-file | grep -c "$TOKEN" || true)"
rec run_file_readable_by_app "$(dk exec sec-run-file sh -c 'test -s /run/secrets/api_token && echo yes')"
rec run_file_in_env "$(dk exec sec-run-file sh -c 'env | grep -c API_TOKEN' || true)"
dk rm -f sec-run-env sec-run-file >/dev/null

step "7. Logs: an app that prints its configuration"
dk run --name sec-logs -e API_TOKEN="$TOKEN" alpine:latest sh -c 'echo "starting with config: $(env | grep ^API_ | sort | paste -sd" " -)"' >/dev/null
rec token_in_logs "$(dk logs sec-logs 2>&1 | grep -c "$TOKEN" || true)"
dk rm -f sec-logs >/dev/null

step "8. Build checks catch some of it before you build"
chk() { dk build --check -f "$DF/$1" "$DF" 2>&1 | grep -c 'SecretsUsedInArgOrEnv' || true; }
rec check_env_warnings "$(chk Dockerfile.env)"
rec check_arg_warnings "$(chk Dockerfile.arg)"
rec check_secret_warnings "$(chk Dockerfile.secret)"
rec check_rm_warnings "$(chk Dockerfile.rm)"

echo
echo "Results saved to $OUT. Run ./verify.sh next."
