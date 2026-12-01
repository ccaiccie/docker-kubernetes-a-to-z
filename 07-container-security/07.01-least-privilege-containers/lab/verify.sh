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
has() { if v "$1" | grep -q -- "$2"; then ok "$3"; else no "$3" "$(v "$1")"; fi; }
check default_uid 0 "by default the process is root (uid 0)"
check default_caps 14 "...with Docker's 14 default capabilities"
check default_seccomp 2 "...under a seccomp filter (mode 2)"
check default_no_new_privs 0 "...and no_new_privs off"
has daemon_security_options seccomp "the daemon reports seccomp"
check host_owner_container_root 0 "a file written by container root is owned by root on the host"
check host_owner_with_user_flag "$(id -u)" "with --user it is owned by your uid"
check user_uid 1000 "--user 1000:1000 runs as uid 1000"
check user_caps 0 "...with no effective capabilities"
check root_reads_600_file yes "root reads another user's 600 file"
check without_dac_override "Permission denied" "...but not without CAP_DAC_OVERRIDE"
check root_chown "chown: ok" "root can chown"
check root_chown_cap_drop_all "chown: operation not permitted" "...but not with --cap-drop ALL"
check cap_drop_all_caps 0 "--cap-drop ALL leaves 0 capabilities"
has nginx_cap_drop_all '^exited | chown' "nginx with no capabilities exits (chown failed)"
has nginx_chown_only '^running | setgid(101) failed' "nginx with CHOWN only: workers fail setgid"
has nginx_chown_only '| none$' "...and serves nothing"
check nginx_three_caps "running | no error | HTTP/1.1 200" "nginx works with CHOWN, SETUID, SETGID"
check suid_uid 1000 "a setuid binary run by uid 1000..."
check suid_euid 0 "...gets effective uid 0"
check suid_caps 14 "...and all 14 capabilities back"
check nnp_euid 1000 "no-new-privileges keeps euid 1000"
check nnp_caps 0 "...and 0 capabilities"
check nnp_flag 1 "...with NoNewPrivs set"
check readonly_write "Read-only file system" "--read-only blocks writes"
check readonly_tmpfs_write ok "...while a tmpfs stays writable"
check seccomp_default_keyctl "keyctl: blocked (operation not permitted)" "the default seccomp profile blocks keyctl"
check unconfined_seccomp_mode 0 "seccomp=unconfined turns the filter off"
check unconfined_keyctl "keyctl: allowed" "...and keyctl is allowed"
s=$(v spawn_with_limit_20 | grep -o 'started=[0-9]*' | cut -d= -f2)
[ -n "$s" ] && [ "$s" -lt 20 ] && v spawn_with_limit_20 | grep -q 'resource temporarily unavailable' && ok "--pids-limit 20 stops new processes" || no "pids limit" "$(v spawn_with_limit_20)"
check spawn_without_limit "started=50 failed=0" "without a limit all 50 start"
check hardened_response "hardened app | uid 65532 | served by <container>" "the hardened service answers"
check hardened_who "uid=65532 euid=65532 caps=0 seccomp=2 no_new_privs=1" "...as uid 65532 with no capabilities"
has hardened_inspect 'readonly=true capdrop=\[ALL\] secopt=\[no-new-privileges\] pids=100' "...and inspect shows every setting"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
