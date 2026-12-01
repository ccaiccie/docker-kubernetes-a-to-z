# Lab 03.02: Layers and the build cache

You will see what an image is made of, then measure how instruction order, file changes and `.dockerignore` decide how fast a rebuild is and what ends up in the image. The slow step is a pretend dependency installer (`steps/app/install.sh`) that takes 5 seconds, standing in for a real `npm install`, `pip install` or `apt-get install`.

## What it needs

- Linux with Docker (BuildKit, the default builder) and `bc`.
- The images `alpine:latest` and `nginx:alpine`. If either is missing, `lab.sh` pulls it and `cleanup.sh` removes it again.
- About 80 MB of free disk space while it runs. Nothing is published on any port.

## Run it

```bash
./lab.sh       # about 1 minute. Works on a copy in work/, so steps/ is never modified
./verify.sh    # 25 checks against results.txt
./cleanup.sh   # removes lbc-* images and containers, work/ and logs/
```

Every build log is kept in `logs/`, so you can read exactly which steps say `CACHED`.

## The steps (numbers measured on my machine; 3 runs gave the same results within 0.2 s)

| Step | What happens | Measured |
|---|---|---|
| 1. Layers | inspect nginx:alpine | 8 layers but 20 history entries, 12 of them 0 B (metadata). The biggest layer is 50.1 MB |
| 2. Cache | cold build, then an unchanged rebuild | 6.3 s cold. 0.7 s rebuild, every step CACHED |
| 3. Order | edit one source file | **bad order** (`COPY . .` before the install) 6.3 s, install re-ran. **good order** (deps first, source last) 0.8 s, install cached |
| 4. Cascade | add one line to deps.txt | install re-ran **and** `COPY src/` re-ran, though src/ didn't change. Touching a file (mtime only) invalidated nothing |
| 5. Stale RUN | `RUN date` built twice | the same timestamp both times. `--no-cache` produced a new one |
| 6. Deleting | 30 MB created in one RUN, deleted in the next | image 38.3 MB (alpine is 8.3 MB). Created and deleted in one RUN: 8.3 MB |
| 7. Context | 40 MB of junk, a `.env` and a `.git/` folder next to the Dockerfile | without `.dockerignore`: 40.01 MB context, `.env` copied into a 48.3 MB image. With it: 292 B context, 8.3 MB image, no `.env` |
| 8. Cache mount | `RUN --mount=type=cache` | first build 6.2 s ("cache empty"). After changing deps the layer rebuilt, but the cache mount survived: 1.2 s ("cache hit"). Nothing from the mount is in the image |
| 9. Sharing and the writable layer | compare good and bad images; change files in a running container | the two images share 2 layers (alpine, and the WORKDIR layer). `docker diff` shows A, C and D entries. The container's writable layer is 30 B, and the image is unchanged |

## Safety

- Images are `lbc-*:1`, and the only container is `lbc-rw`. Cleanup removes exactly those.
- The `.env` file contains a fake value made for this lab.
- BuildKit's build cache isn't pruned. Check it with `docker buildx du`, and remove it yourself with `docker builder prune` if you want the space back.
