#!/usr/bin/env bash
# Lesson 05.03 lab: a database in a container, backed up and restored three ways.
# Uses postgres:15-alpine. Containers and volumes are named db-*; host files go to ./work.
# No ports are published: every client connects with docker exec.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
W=$LAB/work
OUT=$LAB/results.txt
IMG=postgres:15-alpine
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
sql() { dk exec "$1" psql -U postgres -d shop -tAc "$2"; }
fingerprint() { sql "$1" "select count(*) || ':' || md5(string_agg(id || ',' || item || ',' || qty, ';' order by id)) from orders"; }
wait_healthy() { for _ in $(seq 120); do [ "$(dk inspect -f '{{.State.Health.Status}}' "$1" 2>/dev/null)" = healthy ] && return 0; sleep 0.5; done; echo "timeout waiting for $1"; return 1; }
pg() { # pg <name> <volume> [extra args]: start postgres with a password file and a health check
  local n=$1 v=$2; shift 2
  dk run -d --name "$n" -v "$v:/var/lib/postgresql/data" -v "$W/secrets:/run/secrets:ro" \
    -e POSTGRES_PASSWORD_FILE=/run/secrets/pg-password -e POSTGRES_DB=shop \
    --health-cmd 'pg_isready -U postgres -d shop' --health-interval 1s --health-retries 60 "$@" "$IMG" >/dev/null; }

if ! dk image inspect "$IMG" >/dev/null 2>&1; then dk pull "$IMG" && touch "$LAB/.pulled-postgres"; fi
"$LAB/cleanup.sh" --keep-image >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W/secrets" "$W/backups"
head -c 18 /dev/urandom | base64 | tr -d '/+=' > "$W/secrets/pg-password"   # lab-only random password
chmod 644 "$W/secrets/pg-password"

step "1. Start PostgreSQL with a named volume and a health check"
rec image_volume "$(dk image inspect $IMG -f '{{json .Config.Volumes}}')"
rec image_stopsignal "$(dk image inspect $IMG -f '{{.Config.StopSignal}}')"
s=$(date +%s%N); pg db-pg db-data; wait_healthy db-pg; e=$(date +%s%N)
rec seconds_to_healthy "$(printf '%.1f' "$(echo "($e - $s)/1000000000" | bc -l)")"
rec server_version "$(sql db-pg 'show server_version')"

step "2. Some data, and a fingerprint of it"
sql db-pg "create table orders(id serial primary key, item text not null, qty int not null)" >/dev/null
sql db-pg "insert into orders(item, qty) select 'item-' || g, g % 7 + 1 from generate_series(1,10000) g" >/dev/null
FP=$(fingerprint db-pg); rec fingerprint_original "$FP"

step "3. The anonymous-volume trap"
dk run -d --name db-anon -e POSTGRES_PASSWORD=not-a-real-password $IMG >/dev/null; sleep 2
rec anon_volume_name_len "$(dk inspect -f '{{range .Mounts}}{{if eq .Destination "/var/lib/postgresql/data"}}{{len .Name}}{{end}}{{end}}' db-anon)"
rec env_password_visible "$(dk inspect -f '{{range .Config.Env}}{{println .}}{{end}}' db-anon | grep -c '^POSTGRES_PASSWORD=' || true)"
rec file_password_visible "$(dk inspect -f '{{range .Config.Env}}{{println .}}{{end}}' db-pg | grep -c '^POSTGRES_PASSWORD=' || true)"
dk rm -f -v db-anon >/dev/null

step "4. The volume outlives the container"
dk rm -f db-pg >/dev/null
pg db-pg db-data; wait_healthy db-pg
rec fingerprint_after_recreate "$( [ "$(fingerprint db-pg)" = "$FP" ] && echo same || echo different)"

step "5. Logical backup with pg_dump, restored into a brand new database"
dk exec db-pg pg_dump -U postgres -d shop -Fc > "$W/backups/shop.dump"
dk exec db-pg pg_dump -U postgres -d shop > "$W/backups/shop.sql"
rec dump_custom_kb "$(( $(stat -c %s "$W/backups/shop.dump") / 1024 ))"
rec dump_plain_kb "$(( $(stat -c %s "$W/backups/shop.sql") / 1024 ))"
rec dump_plain_has_copy "$(grep -c '^COPY public.orders' "$W/backups/shop.sql")"
pg db-restore db-restore-data; wait_healthy db-restore
s=$(date +%s%N); dk exec -i db-restore pg_restore -U postgres -d shop --no-owner < "$W/backups/shop.dump"; e=$(date +%s%N)
rec restore_seconds "$(printf '%.1f' "$(echo "($e - $s)/1000000000" | bc -l)")"
rec fingerprint_after_restore "$( [ "$(fingerprint db-restore)" = "$FP" ] && echo same || echo different)"

step "6. pg_dump while the database is busy: a consistent snapshot"
dk exec -d db-pg sh -c 'for i in $(seq 1 400); do psql -U postgres -d shop -qc "insert into orders(item, qty) select '"'"'busy'"'"', 1 from generate_series(1,100)"; done'
sleep 1
dk exec db-pg pg_dump -U postgres -d shop -Fc > "$W/backups/busy.dump"
LIVE=$(sql db-pg "select count(*) from orders")
pg db-restore2 db-restore2-data; wait_healthy db-restore2
dk exec -i db-restore2 pg_restore -U postgres -d shop --no-owner < "$W/backups/busy.dump"
GOT=$(sql db-restore2 "select count(*) from orders")
rec busy_rows_in_dump "$GOT"
rec busy_rows_whole_batches "$( [ $(( (GOT - 10000) % 100 )) -eq 0 ] && echo yes || echo no)"
rec busy_live_was_ahead "$( [ "$LIVE" -ge "$GOT" ] && echo yes || echo no)"
for _ in $(seq 120); do [ "$(sql db-pg "select count(*) from orders")" = 50000 ] && break; sleep 0.5; done

step "7. File-level backup, done the right way: stop first"
FP2=$(fingerprint db-pg)
s=$(date +%s%N); dk stop db-pg >/dev/null; e=$(date +%s%N)
rec stop_seconds "$(printf '%.1f' "$(echo "($e - $s)/1000000000" | bc -l)")"
rec stop_log "$(dk logs db-pg 2>&1 | grep -o 'received fast shutdown request\|database system is shut down' | sort -u | paste -sd'|' -)"
dk run --rm -v db-data:/data:ro -v "$W/backups:/backup" alpine:latest tar czf /backup/db-data.tar.gz -C /data .
rec tar_kb "$(( $(stat -c %s "$W/backups/db-data.tar.gz") / 1024 ))"
dk volume create db-files-restored >/dev/null
dk run --rm -v db-files-restored:/data -v "$W/backups:/backup:ro" alpine:latest tar xzf /backup/db-data.tar.gz -C /data
pg db-files db-files-restored; wait_healthy db-files
rec fingerprint_file_restore "$( [ "$(fingerprint db-files)" = "$FP2" ] && echo same || echo different)"

echo
echo "Results saved to $OUT. Run ./verify.sh next."
