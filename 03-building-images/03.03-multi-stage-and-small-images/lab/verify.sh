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
lt() { awk -v a="$(v "$1")" -v b="$2" 'BEGIN{exit !(a<b)}' && ok "$3" || no "$3" "$(v "$1")"; }
gt() { awk -v a="$(v "$1")" -v b="$2" 'BEGIN{exit !(a>b)}' && ok "$3" || no "$3" "$(v "$1")"; }
gt size_single_mb 300 "single-stage image is over 300 MB"
check single_has_source "go.mod,main.go,main_test.go" "single-stage image contains the source code"
v single_has_go | grep -q '^go version' && ok "single-stage image contains the Go toolchain" || no "go in single" "$(v single_has_go)"
check single_uid uid=0 "single-stage image runs as root"
lt size_alpine_mb 20 "multi-stage on alpine is under 20 MB"
lt size_distroless_mb 10 "multi-stage on distroless static is under 10 MB"
lt size_scratch_mb 7 "multi-stage on scratch is under 7 MB"
check default_target_user 65532 "default target (last stage) is distroless nonroot"
check distroless_skipped_test 0 "BuildKit skipped the unused test stage"
check test_result "--- PASS: TestInfoMentionsUID" "--target test ran the tests"
lt bin_stripped_kb "$(v bin_debug_kb)" "-ldflags \"-s -w\" made the binary smaller"
v bin_static | grep -q 'Not a valid dynamic program' && ok "CGO_ENABLED=0 produced a static binary" || no "static binary" "$(v bin_static)"
check shell_single yes "single-stage image has a shell"
check shell_distroless no "distroless has no shell"
check shell_scratch no "scratch has no shell"
check source_in_distroless 0 "no .go source files in the distroless image"
check info_scratch "uid=65532, ca_certificates=missing, etc_passwd=missing, tzdata=missing, tmp=missing" "scratch has no CA certs, passwd, tzdata or /tmp"
check info_distroless "uid=65532, ca_certificates=present, etc_passwd=present, tzdata=ok, tmp=present" "distroless static adds CA certs, passwd, tzdata and /tmp"
v web_reply | grep -q "uid=65532" && ok "the distroless web server answers as uid 65532" || no "web reply" "$(v web_reply)" # "the distroless web server answers as uid 65532" 
check exec_sh_error 'exec: "sh": executable file not found in $PATH' "docker exec sh fails on distroless"
check debug_ps "1 65532 /app/server" "a debug container in the same PID namespace sees the server"
check debug_wget ok "a debug container in the same network namespace reaches it"
check rebuild_reply "hi from" "the edited code was rebuilt"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
