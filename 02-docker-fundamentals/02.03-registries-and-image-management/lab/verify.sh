#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "$0")"; [ -f results.txt ] || { echo "run ./lab.sh first"; exit 1; }; . ./results.txt
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }
check "image has a registry digest (sha256)"                     '[[ "$digest" == sha256:* ]]'
check "architecture matches this host ($(uname -m))"              '[ "$arch" = amd64 -a "$(uname -m)" = x86_64 ] || [ "$arch" = arm64 -a "$(uname -m)" = aarch64 ]'
check "pull by digest downloaded no layers"                       '[ "$digest_pull_downloaded" = no ]'
check "manifest list lists several platforms (>1)"                '[ "$platforms" -gt 1 ]'
check "our registry catalog contains lab/busybox"                 '[[ "$catalog" == *lab/busybox* ]]'
check "pull-back from our registry: same image ID (same content)"   '[ "$local_image_id" = "$image_id" ]'
check "single-platform push got a NEW manifest digest"            '[ "$local_registry_digest" != "$digest" ]'
check "imagetools copy preserved the Docker Hub digest"           '[ "$copy_digest" = "$digest" ]'
check "save/load restored the same image ID"                      '[ "$image_id_after_load" = "$image_id" ]'
echo; echo "$pass passed, $fail failed"; [ "$fail" -eq 0 ]
