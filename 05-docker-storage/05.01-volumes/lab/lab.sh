#!/usr/bin/env bash
# Lesson 05.01 lab: the writable layer vs volumes.
# Creates containers, volumes and one tiny image, all named vol-*. No ports are published.
# It never runs docker volume prune, and only removes volumes it created itself.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
OUT=$LAB/results.txt
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
ex() { dk exec "$@" 2>&1 || true; }
anonvol() { dk inspect -f '{{range .Mounts}}{{if eq .Destination "/cache"}}{{.Name}}{{end}}{{end}}' "$1"; }

for img in alpine:latest nginx:alpine; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull "$img" && touch "$LAB/.pulled-${img//[:\/]/_}"; fi
done
"$LAB/cleanup.sh" --keep-image >/dev/null 2>&1 || true
: > "$OUT"
dk image inspect vol-anon:1 >/dev/null 2>&1 || dk build -q -t vol-anon:1 -f "$LAB/anon.Dockerfile" "$LAB" >/dev/null

step "1. Data in the writable layer dies with the container"
dk run -d --name vol-temp alpine:latest sh -c 'mkdir -p /data && echo "order #1001" > /data/orders.txt && head -c 20000000 /dev/urandom > /data/blob.bin && sleep 600' >/dev/null
sleep 2
rec writable_layer_size "$(dk ps -s --filter name=^vol-temp$ --format '{{.Size}}' | cut -d' ' -f1)"
rec writable_file "$(ex vol-temp cat /data/orders.txt)"
dk rm -f vol-temp >/dev/null
rec after_rm_new_container "$(dk run --rm alpine:latest cat /data/orders.txt 2>&1 | grep -o 'No such file or directory' | head -1)"

step "2. A named volume outlives its containers"
dk volume create --label lesson=05.01 vol-data >/dev/null
rec volume_driver "$(dk volume inspect vol-data -f '{{.Driver}}')"
rec volume_mountpoint "$(dk volume inspect vol-data -f '{{.Mountpoint}}')"
rec volume_label "$(dk volume inspect vol-data -f '{{index .Labels "lesson"}}')"
dk run --rm -v vol-data:/data alpine:latest sh -c 'echo "order #1001" > /data/orders.txt'
rec writer_gone "$(dk ps -a --filter ancestor=alpine:latest --filter volume=vol-data -q | wc -l)"
rec read_back "$(dk run --rm --mount type=volume,src=vol-data,dst=/data alpine:latest cat /data/orders.txt)"

step "3. Volumes and the container's size"
dk run -d --name vol-big -v vol-data:/data alpine:latest sh -c 'head -c 20000000 /dev/urandom > /data/blob.bin && sleep 600' >/dev/null
sleep 2
rec size_writing_to_volume "$(dk ps -s --filter name=^vol-big$ --format '{{.Size}}' | cut -d' ' -f1)"
rec volume_size_df "$(dk system df -v --format '{{range .Volumes}}{{if eq .Name "vol-data"}}{{.Size}}{{end}}{{end}}' 2>/dev/null)"
rec volume_links "$(dk system df -v --format '{{range .Volumes}}{{if eq .Name "vol-data"}}{{.Links}}{{end}}{{end}}' 2>/dev/null)"

step "4. Sharing a volume, and read-only mounts"
dk run -d --name vol-writer -v vol-data:/data alpine:latest sh -c 'for i in 1 2 3; do echo "event $i" >> /data/events.log; sleep 1; done; sleep 600' >/dev/null
dk run -d --name vol-reader -v vol-data:/data:ro alpine:latest sleep 600 >/dev/null
sleep 4
rec reader_sees "$(ex vol-reader wc -l /data/events.log | awk '{print $1}')"
rec reader_write "$(ex vol-reader sh -c 'echo x >> /data/events.log' | grep -o 'Read-only file system' | head -1)"
rec reader_mount_rw "$(dk inspect -f '{{range .Mounts}}{{.RW}}{{end}}' vol-reader)"

step "5. An in-use volume can't be removed"
rec rm_in_use "$(dk volume rm vol-data 2>&1 | grep -o 'volume is in use' | head -1)"

step "6. Pre-population: an empty volume gets the image's files"
dk run -d --name vol-web -v vol-site:/usr/share/nginx/html nginx:alpine >/dev/null; sleep 1
rec prepopulated "$(dk run --rm -v vol-site:/site alpine:latest ls /site | sort | paste -sd, -)"
dk run -d --name vol-web-nocopy --mount type=volume,src=vol-empty,dst=/usr/share/nginx/html,volume-nocopy nginx:alpine >/dev/null; sleep 1
rec nocopy_files "$(dk run --rm -v vol-empty:/site alpine:latest ls /site | wc -l)"
dk run --rm -v vol-site:/site alpine:latest sh -c 'echo "<h1>my content</h1>" > /site/index.html'
dk rm -f vol-web >/dev/null; dk run -d --name vol-web -v vol-site:/usr/share/nginx/html nginx:alpine >/dev/null; sleep 1
rec non_empty_not_overwritten "$(ex vol-web cat /usr/share/nginx/html/index.html)"

step "7. Anonymous volumes from a VOLUME instruction"
rec image_declares "$(dk image inspect vol-anon:1 -f '{{json .Config.Volumes}}')"
dk run -d --name vol-anon-a vol-anon:1 >/dev/null; sleep 1
A=$(anonvol vol-anon-a)
rec anon_name_len "${#A}"
dk rm -f vol-anon-a >/dev/null
rec anon_after_rm "$(dk volume ls -q | grep -cx "$A" || true)"
dk volume rm "$A" >/dev/null
dk run -d --name vol-anon-b vol-anon:1 >/dev/null; sleep 1
B=$(anonvol vol-anon-b)
dk rm -f -v vol-anon-b >/dev/null
rec anon_after_rm_v "$(dk volume ls -q | grep -cx "$B" || true)"
dk run -d --rm --name vol-anon-c vol-anon:1 >/dev/null; sleep 1
C=$(anonvol vol-anon-c)
dk stop -t 1 vol-anon-c >/dev/null; sleep 2
rec anon_after_rm_flag "$(dk volume ls -q | grep -cx "$C" || true)"
dk run -d --name vol-anon-d -v vol-named-cache:/cache vol-anon:1 >/dev/null; sleep 1
rec named_overrides_anon "$(dk inspect -f '{{range .Mounts}}{{if eq .Destination "/cache"}}{{.Name}}{{end}}{{end}}' vol-anon-d)"

step "8. Listing what you created"
rec labeled_volumes "$(dk volume ls -q --filter label=lesson=05.01 | sort | paste -sd, -)"
rec lab_volumes "$(dk volume ls -q --filter name=vol- | sort | paste -sd, -)"

echo
echo "Results saved to $OUT. Run ./verify.sh next."
