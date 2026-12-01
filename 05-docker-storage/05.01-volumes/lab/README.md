# Lab 05.01: Volumes

Where container data lives: the writable layer (gone with the container) vs named volumes (kept until you delete them), plus sharing, read-only mounts, pre-population and anonymous volumes.

## What it needs

- Linux with Docker, and `alpine:latest` and `nginx:alpine` (pulled if missing, removed again by cleanup).
- The lab builds one tiny image, `vol-anon:1` (alpine with `VOLUME /cache`). No ports are published.
- It **never** runs `docker volume prune`, and it removes only the containers, volumes and image it created (all named `vol-…`, plus the anonymous volumes of its own containers).

## Run it

```bash
./lab.sh       # about 40 seconds
./verify.sh    # 20 checks against results.txt
./cleanup.sh   # removes vol-* containers, vol-* volumes and vol-anon:1
```

## What I measured (3 runs, identical)

| Step | Result |
|---|---|
| 1. Writable layer | 20 MB written → container size 20MB. After `docker rm`, a new container gets "No such file or directory" |
| 2. Named volume | driver `local`, mountpoint `/var/lib/docker/volumes/vol-data/_data`. Data written by a removed container reads back as `order #1001` (also with `--mount` syntax) |
| 3. Size | writing 20 MB into the volume leaves the container at 0B. `docker system df -v` shows the volume at 20MB with 1 link |
| 4. Sharing | a second container sees all 3 lines the writer appended. With `:ro`, writing fails: "Read-only file system" (RW=false) |
| 5. In use | `docker volume rm` → "volume is in use" |
| 6. Pre-population | an empty volume mounted on nginx's html directory gets `50x.html,index.html`. With `volume-nocopy`: 0 files. A non-empty volume is not overwritten |
| 7. Anonymous | `VOLUME /cache` → a 64-character random volume name. `docker rm` keeps it (1), `docker rm -v` removes it (0), `--rm` removes it (0). A named `-v` replaces it |
