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
check image_volume '{"/var/lib/postgresql/data":{}}' "the image declares a VOLUME for its data"
check image_stopsignal SIGINT "the image stops with SIGINT (fast shutdown)"
v fingerprint_original | grep -q '^10000:' && ok "10,000 rows loaded and fingerprinted" || no "fingerprint" "$(v fingerprint_original)"
check anon_volume_name_len 64 "without -v, the data goes to an anonymous volume"
check env_password_visible 1 "POSTGRES_PASSWORD is visible in docker inspect"
check file_password_visible 0 "POSTGRES_PASSWORD_FILE keeps it out of inspect"
check fingerprint_after_recreate same "a new container on the same volume has identical data"
check dump_plain_has_copy 1 "the plain dump is SQL with a COPY of the table"
check fingerprint_after_restore same "pg_restore into a fresh database: identical data"
check busy_rows_whole_batches yes "a dump taken under load contains only whole transactions"
check busy_live_was_ahead yes "the live database had moved on: the dump is a snapshot"
check stop_log "database system is shut down|received fast shutdown request" "docker stop gives a clean fast shutdown"
check fingerprint_file_restore same "a stopped-database file copy restores with identical data"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
