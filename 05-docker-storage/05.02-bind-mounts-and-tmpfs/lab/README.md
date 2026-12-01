# Lab 05.02: Bind mounts, tmpfs and read-only file systems

When data belongs to the host (bind mounts), when it should never touch the disk (tmpfs), and how to make a container's own file system read-only.

## What it needs

- Linux with Docker, and `alpine:latest` and `nginx:alpine` (pulled if missing, removed by cleanup).
- Port 8130 free on 127.0.0.1.
- Every host file the lab touches lives in `./work`, which cleanup deletes. Some files are created as root on purpose, so cleanup removes them through a throwaway container.

## Run it

```bash
./lab.sh       # about 30 seconds
./verify.sh    # 27 checks against results.txt
./cleanup.sh   # removes bm-* containers and ./work
```

## What I measured (3 runs, identical)

| Step | Result |
|---|---|
| 1. Live files | nginx serves `version 1`. After editing the file on the host: `version 2`, no restart needed. Mount type `bind`, RW false |
| 2. Ownership | a file written by a default (root) container is owned by `root` on the host, and you can't edit it. With `--user $(id -u):$(id -g)` it's yours |
| 3. Missing source | `-v` creates the missing directory, owned by root. `--mount` refuses: "bind source path does not exist" |
| 4. Hiding | bind-mounting an empty directory over nginx's html shows 0 files (the image has 2) |
| 5. Read-only | writing fails with "Read-only file system". The host file is unchanged |
| 6. Inode trap | `echo > file` shows up in a single-file bind mount. `sed -i` creates a new inode: the host has `mode=three`, the container still has `mode=two` until restart |
| 7. tmpfs | `tmpfs 10.0M`. 5 MB fits. A 20 MB write fails at exactly 10485760 bytes. The container's size stays 0B, and the mount is empty after a restart |
| 8. Read-only root | `--read-only` blocks writes. `--tmpfs /tmp` gives a writable /tmp. nginx alone exits with `mkdir() "/var/cache/nginx/client_temp" failed (30: Read-only file system)`. With tmpfs for /var/cache/nginx, /run and /tmp it runs and serves pages |
