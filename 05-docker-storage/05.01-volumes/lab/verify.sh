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
check writable_layer_size 20MB "20 MB written to the writable layer grows the container"
check after_rm_new_container "No such file or directory" "the writable layer's data is gone after rm"
check volume_driver local "named volume uses the local driver"
check volume_mountpoint /var/lib/docker/volumes/vol-data/_data "it lives under /var/lib/docker/volumes"
check read_back "order #1001" "data survives the container that wrote it"
check size_writing_to_volume 0B "writing to a volume doesn't grow the container"
check volume_size_df 20MB "docker system df -v shows the data in the volume"
check reader_sees 3 "a second container sees the writer's data live"
check reader_write "Read-only file system" ":ro mounts can't be written"
check reader_mount_rw false "inspect shows RW=false"
check rm_in_use "volume is in use" "an in-use volume can't be removed"
check prepopulated "50x.html,index.html" "an empty volume is pre-populated from the image"
check nocopy_files 0 "volume-nocopy leaves it empty"
check non_empty_not_overwritten "<h1>my content</h1>" "a non-empty volume is not overwritten"
check image_declares '{"/cache":{}}' "the image declares VOLUME /cache"
check anon_name_len 64 "anonymous volumes get a random 64-character name"
check anon_after_rm 1 "docker rm keeps the anonymous volume"
check anon_after_rm_v 0 "docker rm -v removes it"
check anon_after_rm_flag 0 "--rm removes it automatically"
check named_overrides_anon vol-named-cache "a named volume replaces the anonymous one"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
