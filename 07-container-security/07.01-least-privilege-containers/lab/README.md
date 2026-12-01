# Lab 07.01: Least-privilege containers

Measures what a container can do by default, and what each hardening option takes away: a non-root user, dropped capabilities, no-new-privileges, a read-only root filesystem, the seccomp filter and a process limit. It finishes with one service that uses all of them.

## What it needs

- Linux with Docker, plus `curl`.
- Images: `golang:alpine`, `alpine:latest`, `nginx:alpine` (pulled if missing, removed by cleanup only if the lab pulled them). The lab builds `lp-tools:1`, a small Go probe (`tool/`). Every image it builds carries the label `course.lab=lp`.
- Port 8170 free on 127.0.0.1 (step 8 only).

## Run it

```bash
./lab.sh       # about 1.5 minutes
./verify.sh    # 34 checks against results.txt
./cleanup.sh   # removes lp-* containers, the lab's images and work/
```

## The probe (`tool/main.go`)

- `lp who`: uid, effective uid, effective capabilities (decoded from `/proc/self/status`), seccomp mode, no_new_privs
- `lp keyctl`: calls the `keyctl` syscall, which Docker's default seccomp profile blocks
- `lp chown FILE`: tries to change a file's owner (needs CAP_CHOWN)
- `lp spawn N`: starts N child processes and reports how many succeeded
- `lp web`: a tiny HTTP server for the hardened service
- `lp-suid` is a copy of `lp`, owned by root with the setuid bit set, to show why no-new-privileges matters

## What I measured (3 runs, identical)

| Step | Result |
|---|---|
| 1. defaults | uid 0, 14 capabilities, seccomp mode 2, no_new_privs 0. Daemon: apparmor, cgroupns, seccomp (no user namespace remapping). A file written by container root to a bind mount is owned by uid 0 on the host; with `--user` it's owned by your uid |
| 2. --user 1000:1000 | uid 1000, 0 capabilities |
| 3. capabilities | root reads another user's mode-600 file, but not with `--cap-drop DAC_OVERRIDE` (Permission denied). root can chown, but not with `--cap-drop ALL`. nginx with no capabilities exits (`chown(... client_temp, 101) failed`); with CHOWN only the workers fail `setgid(101)` and nothing is served; with CHOWN, SETUID and SETGID it serves 200 |
| 4. setuid | uid 1000 runs `lp-suid` → euid 0 and all 14 capabilities. With `--security-opt no-new-privileges`: euid 1000, 0 capabilities, NoNewPrivs 1 |
| 5. read-only | `touch /x` → Read-only file system; `--tmpfs /tmp` stays writable |
| 6. seccomp | `keyctl` blocked (operation not permitted); with `seccomp=unconfined` the mode is 0 and keyctl is allowed |
| 7. pids | `--pids-limit 20`: 15 of 50 processes started (resource temporarily unavailable); without a limit, 50 of 50 |
| 8. hardened | `--user 65532:65532 --cap-drop ALL --read-only --tmpfs /tmp --security-opt no-new-privileges --pids-limit 100 --memory 64m` answers HTTP on 127.0.0.1:8170 as uid 65532, 0 capabilities, seccomp 2, no_new_privs 1 |

## Experiment

- Find the smallest capability set for another image you use: start from `--cap-drop ALL` and add back one at a time.
- Run `lp who` with `--privileged` and compare (then don't use it).
- Add the same settings to a Compose file: `user`, `cap_drop`, `read_only`, `tmpfs`, `security_opt`, `pids_limit`.
