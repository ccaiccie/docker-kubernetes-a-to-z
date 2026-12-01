#!/usr/bin/env bash
# Lesson 03.02 lab: layers and the build cache.
# Works on a copy of steps/ in work/ (so your files are never modified), builds
# images named lbc-*:1 from alpine:latest and nginx:alpine, publishes no ports.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
W=$LAB/work
OUT=$LAB/results.txt
RUNID=$(date +%s)
: > "$OUT"
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
# build <tag> <context> <dockerfile> [args...] -> sets LOG (the build log) and T (seconds)
n=0
build() {
  local tag=$1 ctx=$2 file=$3; shift 3; n=$((n+1)); LOG=$LAB/logs/$n-$tag.log
  local s e; s=$(date +%s%N)
  dk build --progress=plain --label course.lab=lbc -t "lbc-$tag:1" -f "$ctx/$file" "$@" "$ctx" > "$LOG" 2>&1
  e=$(date +%s%N); T=$(printf '%.1f' "$(echo "($e - $s) / 1000000000" | bc -l)")
}
# did the step whose text matches $2 run (ran) or come from cache (cached)?
status() { local id; id=$(grep -m1 -E "^#[0-9]+ \[.*\] .*$2" "$1" | cut -d' ' -f1)
  if grep -q "^$id CACHED" "$1"; then echo cached; else echo ran; fi; }
mb() { dk image inspect "$1" --format '{{.Size}}' | awk '{printf "%.1f", $1/1000000}'; }

for img in alpine:latest nginx:alpine; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull "$img" && touch "$LAB/.pulled-${img//[:\/]/_}"; fi
done
command -v bc >/dev/null || { echo "bc is missing: sudo apt install bc"; exit 1; }
rm -rf "$W" "$LAB/logs"; mkdir -p "$LAB/logs"; cp -r "$LAB/steps" "$W"
# a unique version so no earlier lab run can satisfy the "changed source" builds from cache
echo "run-$RUNID" > "$W/app/src/version.txt"

step "1. An image is a stack of layers"
rec nginx_layers "$(dk image inspect nginx:alpine --format '{{len .RootFS.Layers}}')"
rec nginx_history_lines "$(dk history -q nginx:alpine | wc -l)"
rec nginx_empty_layers "$(dk history --format '{{.Size}}' nginx:alpine | grep -c '^0B$')"
rec nginx_biggest "$(dk history --format '{{.Size}}|{{.CreatedBy}}' nginx:alpine | sort -t'|' -k1 -h | tail -1 | cut -c1-60)"
rec alpine_layers "$(dk image inspect alpine:latest --format '{{len .RootFS.Layers}}')"

step "2. Cold build, then an unchanged rebuild"
build good "$W/app" Dockerfile.good --no-cache; rec good_cold_s "$T"
rec good_cold_install "$(status "$LOG" 'RUN ./install.sh')"
build good "$W/app" Dockerfile.good; rec good_rebuild_s "$T"
rec good_rebuild_cached_steps "$(grep -c ' CACHED$' "$LOG")"
rec good_rebuild_install "$(status "$LOG" 'RUN ./install.sh')"
build bad "$W/app" Dockerfile.bad --no-cache; rec bad_cold_s "$T"
rec app_output "$(dk run --rm lbc-good:1)"

step "3. Change one source file: bad order vs good order"
echo "run-$RUNID-edit" > "$W/app/src/version.txt"
build bad "$W/app" Dockerfile.bad; rec bad_after_edit_s "$T"
rec bad_after_edit_install "$(status "$LOG" 'RUN ./install.sh')"
build good "$W/app" Dockerfile.good; rec good_after_edit_s "$T"
rec good_after_edit_install "$(status "$LOG" 'RUN ./install.sh')"
rec good_after_edit_copy_src "$(status "$LOG" 'COPY src/')"
rec app_output_edit "$(dk run --rm lbc-good:1)"

step "4. Change an early file: everything after it rebuilds"
echo "date-utils==0.9.$RUNID" >> "$W/app/deps.txt"
build good "$W/app" Dockerfile.good; rec good_after_deps_s "$T"
rec good_after_deps_install "$(status "$LOG" 'RUN ./install.sh')"
rec good_after_deps_copy_src "$(status "$LOG" 'COPY src/')"
rec app_output_deps "$(dk run --rm lbc-good:1)"
rec mtime_only "$(touch "$W/app/src/app.sh"; build good "$W/app" Dockerfile.good; status "$LOG" 'COPY src/')"

step "5. The cache key is the instruction, not its result"
build stale "$W/stale" Dockerfile; s1=$(dk run --rm lbc-stale:1)
sleep 2
build stale "$W/stale" Dockerfile; s2=$(dk run --rm lbc-stale:1)
build stale "$W/stale" Dockerfile --no-cache; s3=$(dk run --rm lbc-stale:1)
echo "   first=$s1 second=$s2 no-cache=$s3"
rec stale_same "$([ "$s1" = "$s2" ] && echo yes || echo no)"
rec stale_nocache_new "$([ "$s3" != "$s2" ] && echo yes || echo no)"

step "6. Deleting a file in a later layer doesn't shrink the image"
build bloat2 "$W/bloat" Dockerfile.two-steps
build bloat1 "$W/bloat" Dockerfile.one-step
rec size_alpine_mb "$(mb alpine:latest)"
rec size_two_steps_mb "$(mb lbc-bloat2:1)"
rec size_one_step_mb "$(mb lbc-bloat1:1)"
rec two_steps_history "$(dk history --format '{{.Size}} {{.CreatedBy}}' lbc-bloat2:1 | head -2 | sed 's/ \/bin\/sh -c / /' | cut -c1-45 | paste -sd'|' -)"

step "7. The build context and .dockerignore"
C=$W/context
mkdir -p "$C/junk" "$C/.git"
head -c 40000000 /dev/urandom > "$C/junk/old-build-output.bin"
echo "API_TOKEN=not-a-real-token-lab-only" > "$C/.env"
echo "ref: refs/heads/main" > "$C/.git/HEAD"
build ctx1 "$C" Dockerfile
rec ctx_without_ignore "$(grep -o 'transferring context: [0-9.]*[kMG]*B' "$LOG" | tail -1 | cut -d' ' -f3)"
rec files_without_ignore "$(dk run --rm lbc-ctx1:1 | paste -sd, -)"
cp "$C/dot-dockerignore" "$C/.dockerignore"
build ctx2 "$C" Dockerfile
rec ctx_with_ignore "$(grep -o 'transferring context: [0-9.]*[kMG]*B' "$LOG" | tail -1 | cut -d' ' -f3)"
rec files_with_ignore "$(dk run --rm lbc-ctx2:1 | paste -sd, -)"
rec size_ctx1_mb "$(mb lbc-ctx1:1)"
rec size_ctx2_mb "$(mb lbc-ctx2:1)"

step "8. Cache mounts survive a rebuilt layer"
build cm "$W/cachemount" Dockerfile --build-arg CACHE_ID=lbc-$RUNID; rec cachemount_first_s "$T"
rec cachemount_first_msg "$(grep -E '^#[0-9]+ [0-9.]+ cache (hit|empty):' "$LOG" | head -1 | sed -E 's/^#[0-9]+ [0-9.]+ //')"
echo "pkg-b" >> "$W/cachemount/deps.txt"
build cm "$W/cachemount" Dockerfile --build-arg CACHE_ID=lbc-$RUNID; rec cachemount_second_s "$T"
rec cachemount_second_msg "$(grep -E '^#[0-9]+ [0-9.]+ cache (hit|empty):' "$LOG" | head -1 | sed -E 's/^#[0-9]+ [0-9.]+ //')"
rec cachemount_in_image "$(dk run --rm lbc-cm:1 sh -c 'ls /var/cache/pkgs 2>/dev/null | wc -l')"

step "9. Shared layers and the container's writable layer"
shared=$(comm -12 <(dk image inspect lbc-good:1 --format '{{range .RootFS.Layers}}{{println .}}{{end}}' | sort) \
                  <(dk image inspect lbc-bad:1  --format '{{range .RootFS.Layers}}{{println .}}{{end}}' | sort) | grep -c .)
rec good_bad_shared_layers "$shared"
rec good_layers "$(dk image inspect lbc-good:1 --format '{{len .RootFS.Layers}}')"
dk rm -f lbc-rw >/dev/null 2>&1 || true
dk run -d --name lbc-rw lbc-good:1 sleep 300 >/dev/null
dk exec lbc-rw sh -c 'echo extra >> /app/src/version.txt; echo new > /app/notes.txt; rm /app/install.sh'
rec container_diff "$(dk diff lbc-rw | grep -E '^[ACD] /app' | sort | paste -sd, -)"
rec image_unchanged "$(dk run --rm lbc-good:1 sh -c 'ls /app/install.sh >/dev/null && cat /app/src/version.txt')"
rec rw_size "$(dk ps -a -s --filter name=^lbc-rw$ --format '{{.Size}}')"
dk rm -f lbc-rw >/dev/null

echo
rec images_built "$(dk images --format '{{.Repository}}' | grep -c '^lbc-')"
echo "Build cache on this machine (docker buildx du, last line):"
dk buildx du 2>/dev/null | tail -2 | sed 's/^/   /' || true
echo "Results saved to $OUT. Run ./verify.sh next."
