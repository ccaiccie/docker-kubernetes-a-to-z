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
check registry_api 200 "local registry answers /v2/"
check tags_same_id yes "four tags, one image ID"
check registry_tags '["1","1.4","1.4.2","latest"]' "the registry lists all four tags"
check digests_equal yes "all four tags point to the same digest"
check latest_moved yes "releasing 1.4.3 moved latest"
check pinned_unchanged yes "1.4.2 still points to the old digest"
check pull_latest "version=1.4.3 os=linux arch=amd64" "pulling latest now gives 1.4.3"
check pull_by_digest "version=1.4.2 os=linux arch=amd64" "pulling by digest still gives 1.4.2"
v bad_uppercase_repo | grep -q 'invalid reference format' && ok "uppercase repository names are rejected" || no "uppercase repo" "$(v bad_uppercase_repo)"
check bad_plus_tag "invalid reference format" "a + in a tag is rejected"
check bad_long_tag "invalid reference format" "a 129-character tag is rejected"
check label_version 1.5.0 "the OCI version label was set from a build arg"
check label_revision_matches yes "the revision label matches the sha- tag"
check sha_tag_same_image yes "the version tag and the sha tag are one image"
check index_media_type application/vnd.oci.image.index.v1+json "the multi-platform push is an OCI image index"
check index_platforms "linux/amd64,linux/arm64" "the index lists amd64 and arm64"
v multi_building_on | grep -q 'building on linux/amd64 for linux/arm64' && ok "arm64 was cross-compiled on amd64 (no emulation)" || no "cross-compile" "$(v multi_building_on)"
check pulled_arch_arm64 linux/arm64 "--platform linux/arm64 pulled the arm64 variant"
check run_amd64 "version=2.0.0 os=linux arch=amd64" "the amd64 variant runs here"
check run_arm64_error "exec format error" "the arm64 variant can't run here without emulation"
v file_arm64 | grep -q 'ARM aarch64' && ok "the arm64 binary really is ARM aarch64" || no "arm64 file" "$(v file_arm64)"
v file_amd64 | grep -q 'x86-64' && ok "the amd64 binary really is x86-64" || no "amd64 file" "$(v file_amd64)"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
