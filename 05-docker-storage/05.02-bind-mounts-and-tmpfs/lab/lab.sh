#!/usr/bin/env bash
# Lesson 05.02 lab: bind mounts, tmpfs and read-only file systems.
# All host files live in ./work (created and removed by the lab). Containers are named bm-*.
# One port is published: 127.0.0.1:8130.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
W=$LAB/work
OUT=$LAB/results.txt
ME="$(id -u):$(id -g)"
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
ex() { dk exec "$@" 2>&1 || true; }
web() { curl -s -w ' %{http_code}' http://127.0.0.1:8130/ | tr -d '\n'; }

for img in alpine:latest nginx:alpine; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull "$img" && touch "$LAB/.pulled-${img//[:\/]/_}"; fi
done
"$LAB/cleanup.sh" --keep-image >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W/site"

step "1. A bind mount: the host's files, live"
echo "<h1>version 1</h1>" > "$W/site/index.html"
dk run -d --name bm-web -p 127.0.0.1:8130:80 --mount "type=bind,src=$W/site,dst=/usr/share/nginx/html,readonly" nginx:alpine >/dev/null
for _ in $(seq 30); do curl -s http://127.0.0.1:8130/ >/dev/null && break; sleep 0.2; done
rec served_v1 "$(web)"
echo "<h1>version 2</h1>" > "$W/site/index.html"
rec served_after_host_edit "$(web)"
rec mount_type "$(dk inspect -f '{{range .Mounts}}{{.Type}} {{.RW}}{{end}}' bm-web)"

step "2. Who owns files a container writes?"
mkdir -p "$W/out"
dk run --rm -v "$W/out:/out" alpine:latest sh -c 'echo x > /out/as-root.txt'
dk run --rm --user "$ME" -v "$W/out:/out" alpine:latest sh -c 'echo x > /out/as-me.txt'
rec owner_default "$(stat -c %U "$W/out/as-root.txt")"
rec owner_with_user "$( [ "$(stat -c %u "$W/out/as-me.txt")" = "$(id -u)" ] && echo me || echo other)"
rec host_can_edit_root_file "$( (echo more >> "$W/out/as-root.txt") 2>/dev/null && echo yes || echo no)"

step "3. A source path that doesn't exist"
dk run --rm -v "$W/created-by-v:/x" alpine:latest true
rec v_created_dir "$( [ -d "$W/created-by-v" ] && echo "yes, owner $(stat -c %U "$W/created-by-v")" || echo no)"
set +e; err=$(dk run --rm --mount "type=bind,src=$W/missing,dst=/x" alpine:latest true 2>&1); set -e
rec mount_missing_error "$(echo "$err" | grep -o 'bind source path does not exist' | head -1)"

step "4. Bind-mounting over existing files hides them"
mkdir -p "$W/empty"
dk run -d --name bm-hidden --mount "type=bind,src=$W/empty,dst=/usr/share/nginx/html" nginx:alpine >/dev/null; sleep 1
rec image_files_visible "$(ex bm-hidden ls /usr/share/nginx/html | wc -l)"
rec image_files_without_mount "$(dk run --rm nginx:alpine ls /usr/share/nginx/html | wc -l)"

step "5. Read-only bind mounts"
rec ro_write "$(ex bm-web sh -c 'echo hack > /usr/share/nginx/html/index.html' | grep -o 'Read-only file system' | head -1)"
rec ro_host_unchanged "$(cat "$W/site/index.html")"

step "6. Single-file bind mounts and the inode trap"
echo "mode=one" > "$W/app.conf"
dk run -d --name bm-file --mount "type=bind,src=$W/app.conf,dst=/etc/app.conf,readonly" alpine:latest sleep 600 >/dev/null
echo "mode=two" > "$W/app.conf"                    # writes into the same file (same inode)
rec file_after_overwrite "$(ex bm-file cat /etc/app.conf)"
I1=$(stat -c %i "$W/app.conf")
sed -i 's/two/three/' "$W/app.conf"                # sed -i writes a NEW file and renames it
I2=$(stat -c %i "$W/app.conf")
rec inode_changed "$( [ "$I1" != "$I2" ] && echo yes || echo no)"
rec host_after_sed "$(cat "$W/app.conf")"
rec container_after_sed "$(ex bm-file cat /etc/app.conf)"
dk restart -t 1 bm-file >/dev/null
rec container_after_restart "$(ex bm-file cat /etc/app.conf)"

step "7. tmpfs: memory only, size-limited, gone on stop"
dk run -d --name bm-tmp --tmpfs /scratch:size=10m alpine:latest sleep 600 >/dev/null
rec tmpfs_df "$(ex bm-tmp df -h /scratch | awk 'NR==2{print $1, $2}')"
rec tmpfs_write_5m "$(ex bm-tmp sh -c 'head -c 5000000 /dev/zero > /scratch/five.bin && echo ok')"
rec tmpfs_write_20m "$(ex bm-tmp sh -c 'rm -f /scratch/five.bin; head -c 20000000 /dev/zero > /scratch/twenty.bin; echo "exit=$? size=$(stat -c %s /scratch/twenty.bin)"' | tail -1)"
rec tmpfs_container_size "$(dk ps -s --filter name=^bm-tmp$ --format '{{.Size}}' | cut -d' ' -f1)"
dk restart -t 1 bm-tmp >/dev/null
rec tmpfs_after_restart "$(ex bm-tmp ls /scratch | wc -l)"
rec tmpfs_mount_type "$(dk inspect -f '{{json .HostConfig.Tmpfs}}' bm-tmp)"

step "8. A read-only root file system"
rec readonly_write "$(dk run --rm --read-only alpine:latest sh -c 'touch /etc/x' 2>&1 | grep -o 'Read-only file system' | head -1)"
rec readonly_tmp_with_tmpfs "$(dk run --rm --read-only --tmpfs /tmp alpine:latest sh -c 'touch /tmp/x && echo ok')"
dk run -d --name bm-ro-nginx --read-only nginx:alpine >/dev/null; sleep 2
rec nginx_readonly_state "$(dk inspect -f '{{.State.Status}}' bm-ro-nginx)"
rec nginx_readonly_error "$(dk logs bm-ro-nginx 2>&1 | grep -o 'mkdir() "[^"]*" failed (30: Read-only file system)\|open() "[^"]*" failed (30: Read-only file system)' | head -1)"
dk run -d --name bm-ro-nginx2 --read-only --tmpfs /var/cache/nginx --tmpfs /run --tmpfs /tmp nginx:alpine >/dev/null; sleep 2
rec nginx_readonly_fixed "$(dk inspect -f '{{.State.Status}}' bm-ro-nginx2)"
rec nginx_readonly_serves "$(dk exec bm-ro-nginx2 wget -qO- http://127.0.0.1/ 2>/dev/null | grep -o '<title>[^<]*' | sed 's/<title>//')"

echo
echo "Results saved to $OUT. Run ./verify.sh next."
