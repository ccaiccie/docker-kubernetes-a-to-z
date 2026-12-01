#!/usr/bin/env bash
# Checks the measurements lab.sh recorded in results.txt. PASS/FAIL per check.
set -uo pipefail
cd "$(dirname "$0")"
[ -f results.txt ] || { echo "run ./lab.sh first"; exit 1; }
. ./results.txt
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }
check "app exit code passed through (3)"                    '[ "$exit_app" = 3 ]'
check "command not found -> 127"                            '[ "$exit_notfound" = 127 ]'
check "command cannot be invoked -> 126"                    '[ "$exit_noinvoke" = 126 ]'
check "sleep as PID 1 ignored SIGTERM (stop >= 9 s)"        '[ "$stop_plain_ms" -ge 9000 ]'
check "...and was SIGKILLed: exit 137 (128+9)"              '[ "$stop_plain_exit" = 137 ]'
check "with --init, stop was fast (< 3 s)"                  '[ "$stop_init_ms" -lt 3000 ]'
check "...and ended by SIGTERM: exit 143 (128+15)"          '[ "$stop_init_exit" = 143 ]'
check "OOM: exit 137"                                       '[ "$oom_exit" = 137 ]'
echo "INFO  OOM: State.OOMKilled=$oom_killed (usually true; Docker can occasionally miss the event)"
check "on-failure:3 restarted exactly 3 times"              '[ "$restart_count" = 3 ]'
check "docker update raised memory to 128 MiB"              '[ "$limits_mem_after" = 134217728 ]'
check "health check ended healthy"                          '[ "$health_final" = healthy ]'
check "docker wait / exit code 42"                          '[ "$wait_exit" = 42 ]'
echo; echo "$pass passed, $fail failed"; [ "$fail" -eq 0 ]
