# Lab 02.02: Container Lifecycle Deep Dive

**Needs:** Docker only (and the small `alpine` image, which the lab pulls if missing). Takes about 45 seconds. Free; runs locally.
**Creates only:** containers named `lc-*`. **Never prunes.** `cleanup.sh` removes the `lc-*` containers, plus `alpine` only if the lab pulled it.

```bash
./lab.sh       # 8 experiments; measurements saved to results.txt
./verify.sh    # 12 PASS/FAIL checks on those measurements
./cleanup.sh
```

| Step | Experiment | Expected (measured on Docker 29.10.1) |
|---|---|---|
| 1 | create → start → pause → (exec fails) → unpause → stop → rm | created, running, paused, running, exited, gone |
| 2 | `exit 3`, `nosuchcmd`, `/etc` | 3, 127, 126 |
| 3 | `docker stop` on `sleep` without / with `--init` | ~10.3 s & 137 / ~0.3 s & 143 |
| 4 | `tail /dev/zero` with `-m 16m --memory-swap 16m` | exit 137; `OOMKilled=true` and an `oom` event in most runs |
| 5 | `--restart on-failure:3` on `exit 1` | RestartCount=3, then exited |
| 6 | `-m 64m --cpus 0.5`, then `docker update -m 128m` | 67108864 → 134217728 bytes; stats shows `/ 128MiB` |
| 7 | `--health-cmd 'test -f /tmp/ok'`, then create the file | starting → unhealthy → healthy |
| 8 | `docker wait` on a job that `exit 42`s + `docker events` | 42 and `die exitCode=42` |

## Why OOMKilled is only "INFO" in verify.sh
In repeated runs on the test machine the kernel always killed the process (exit 137), but Docker sometimes failed to record the OOM event. In about 1 run in 5, `OOMKilled` was `false` and no `oom` event was recorded. Treat 137 on a memory-limited container as a probable OOM and confirm it with `docker events`, `docker stats` or the host kernel log.

## Tested
2026-11-27 on Ubuntu 24.04.5, Docker Engine 29.10.1, cgroup v2: 12 passed, 0 failed. Cleanup left the machine's other containers and the pre-existing `alpine` image untouched.
