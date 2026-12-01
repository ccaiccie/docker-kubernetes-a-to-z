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
gt nginx_history_lines "$(v nginx_layers)" "nginx:alpine has more history entries than layers (metadata steps)"
check good_cold_install ran "cold build ran the slow install"
check good_rebuild_install cached "unchanged rebuild: install came from cache"
lt good_rebuild_s 3 "unchanged rebuild took under 3 s"
check bad_after_edit_install ran "bad order: a source edit re-ran the install"
gt bad_after_edit_s 5 "bad order: rebuild after edit took over 5 s"
check good_after_edit_install cached "good order: a source edit kept the install cached"
check good_after_edit_copy_src ran "good order: only COPY src/ re-ran"
lt good_after_edit_s 3 "good order: rebuild after edit took under 3 s"
check good_after_deps_install ran "changing deps.txt re-ran the install"
check good_after_deps_copy_src ran "...and every step after it, even though src/ didn't change"
check mtime_only cached "touching a file (mtime only) didn't invalidate COPY"
check stale_same yes "a cached RUN date kept its old result"
check stale_nocache_new yes "--no-cache ran it again"
gt size_two_steps_mb 35 "create in one RUN, delete in the next: image still ~38 MB"
lt size_one_step_mb 10 "create and delete in one RUN: no growth"
check ctx_with_ignore 292B ".dockerignore shrank the context to a few hundred bytes"
v ctx_without_ignore | grep -q MB && ok "without .dockerignore the context was tens of MB" || no "context without ignore" "$(v ctx_without_ignore)"
v files_without_ignore | grep -q '/app/.env' && ok "without .dockerignore, .env ended up in the image" || no ".env in image" "$(v files_without_ignore)"
v files_with_ignore | grep -q '\.env\|junk\|\.git' && no ".env/junk/.git excluded" "$(v files_with_ignore)" || ok ".env, junk/ and .git/ were kept out"
check cachemount_first_msg "cache empty: downloading..." "cache mount empty on the first build"
check cachemount_second_msg "cache hit: nothing to download" "cache mount reused after the layer was rebuilt"
check cachemount_in_image 0 "the cache mount's contents are not in the image"
v container_diff | grep -q 'A /app/notes.txt' && v container_diff | grep -q 'D /app/install.sh' && ok "docker diff shows added and deleted files" || no "docker diff" "$(v container_diff)"
v image_unchanged | grep -qv extra && ok "the image itself was unchanged" || no "image unchanged" "$(v image_unchanged)"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
