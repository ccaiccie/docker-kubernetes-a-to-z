# Lab 01.01: Linux Essentials (a tour inside a disposable container)

**Needs:** Docker and the small `alpine` image (pulled only if missing). Free; runs locally.
**Safe by design:** the tour runs in an Alpine container started with `--rm`, so every file you create, change or delete disappears when it ends. The host commands are read-only (`uname -r`, `/etc/os-release`, `ss -ltn`, `systemctl is-active docker`).

```bash
./lab.sh       # guided tour: each command printed, then its output and exit status
./verify.sh    # 9 PASS/FAIL checks in fresh containers
./cleanup.sh   # nothing to clean (--rm), removes alpine only if the lab pulled it
```

| Part | Commands | Seen on the test machine |
|---|---|---|
| 1 | `whoami`, `id`, `ls /`, `/etc/os-release` | root (uid 0); the hier(7) tree; "Alpine Linux" |
| 2 | `mkdir -p`, `>`/`>>`, `cp`, `mv`, `ls -l`, `grep`, `find` | hello/world, files listed |
| 3 | `chmod 640` / `755` / `u+x`, then `su mike -c cat` | `-rw-r-----`, `drwxr-xr-x`, `-rwxr-----`; mike gets **Permission denied** (exit 1) |
| 4 | `sleep 300 &`, `ps -o pid,ppid,user,args`, `kill`, `/proc/1/cmdline` | sleep's PPID is 1; gone after kill (TERM by default) |
| 5 | `ls /etc \| wc -l`, `grep -c`, no-match grep, `2>/dev/null`, `> file 2>&1` | 39 entries; 1; exit 1; silent exit 1; error captured in the file |
| 6 | `$PATH`, `which ls`, variable without/with `export` | `/usr/local/sbin:…:/bin`; `/bin/ls`; `[]` vs `[hi]` |
| 7 | `apk info` | 16 packages in a fresh alpine |
| 8 | `uname -r` inside vs on the host | identical (`6.8.0-64-generic`): one shared kernel |

## Tested
2026-11-27 on Ubuntu 24.04.5 with Docker Engine 29.10.1 and alpine 3.22.0: 9 passed, 0 failed. No containers were left behind.
