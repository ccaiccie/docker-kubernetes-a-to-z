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
check served_v1 "<h1>version 1</h1> 200" "nginx serves the host's file"
check served_after_host_edit "<h1>version 2</h1> 200" "an edit on the host is live immediately"
check mount_type "bind false" "inspect: bind mount, read-only"
check owner_default root "files written by a root container are owned by root on the host"
check owner_with_user me "with --user they're owned by you"
check host_can_edit_root_file no "you can't edit the root-owned file from the host"
check v_created_dir "yes, owner root" "-v creates a missing source directory, owned by root"
check mount_missing_error "bind source path does not exist" "--mount refuses a missing source"
check image_files_visible 0 "a bind mount hides the image's files"
check image_files_without_mount 2 "they're still in the image"
check ro_write "Read-only file system" "a read-only bind mount can't be written"
check ro_host_unchanged "<h1>version 2</h1>" "the host file is unchanged"
check file_after_overwrite mode=two "writing into the same file shows up in the container"
check inode_changed yes "sed -i replaces the file (new inode)"
check container_after_sed mode=two "the container still sees the old file"
check container_after_restart mode=three "a restart picks up the new file"
check tmpfs_df "tmpfs 10.0M" "tmpfs mounted with a 10 MB limit"
check tmpfs_write_5m ok "5 MB fits"
check tmpfs_write_20m "exit=1 size=10485760" "20 MB fails at exactly 10 MiB"
check tmpfs_container_size 0B "tmpfs doesn't grow the writable layer"
check tmpfs_after_restart 0 "tmpfs is empty after a restart"
check readonly_write "Read-only file system" "--read-only blocks writes to the root file system"
check readonly_tmp_with_tmpfs ok "a tmpfs gives it a writable /tmp"
check nginx_readonly_state exited "nginx can't start on a read-only root by itself"
check nginx_readonly_error 'mkdir() "/var/cache/nginx/client_temp" failed (30: Read-only file system)' "the log names the directory it needs"
check nginx_readonly_fixed running "tmpfs for its cache and run dirs fixes it"
check nginx_readonly_serves "Welcome to nginx!" "and it serves pages"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
