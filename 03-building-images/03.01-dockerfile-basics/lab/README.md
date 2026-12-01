# Lab 03.01: Dockerfile basics

Nine small Dockerfiles, one per idea. Each step builds an image, runs it, and saves what happened to `results.txt`.

## What it needs

- Linux with Docker (BuildKit is the default builder) and `bc`.
- The images `alpine:latest` and `nginx:alpine`. If either is missing, `lab.sh` pulls it and `cleanup.sh` removes it again.
- Port 8098 free on 127.0.0.1. Set `DFB_PORT` to use another port.

## Run it

```bash
./lab.sh       # builds 16 images named dfb-*:1 and runs the 9 steps (about 1 minute)
./verify.sh    # 29 checks against results.txt
./cleanup.sh   # removes the dfb-* containers and images
```

## The steps

| Step | Folder | What I measured |
|---|---|---|
| 1. FROM + CMD | `steps/01-hello` | prints `Hello from my first image`. CMD and LABEL add metadata only: the image has exactly the same layers as alpine |
| 2. RUN vs CMD | `steps/02-build-vs-run` | two runs 2 s apart show the same "built at" time and different "running at" times. RUN added 1 layer |
| 3. WORKDIR + COPY | `steps/03-workdir-copy` | `WORKDIR /app` then `WORKDIR config` gives `/app/config`. `COPY greeting.txt .` lands in `/app` |
| 4. ENV vs ARG | `steps/04-env-arg` | with `--build-arg BUILD_COLOR=green`, the container sees `APP_MODE=production` but no BUILD_COLOR. The build-time file says green. `-e APP_MODE=development` overrides ENV. **`docker history` shows `BUILD_COLOR=green`**, so never pass secrets as build args |
| 5. Shell vs exec form | `steps/05-shell-vs-exec` | shell form expands `$HOME` to `/root`. Exec form prints `$HOME` literally. Stop times: exec-form app with a SIGTERM trap **0.7 s, exit 0**. Shell form with `&&` (sh stays as PID 1) **10.5 s, exit 137**. `sleep` as PID 1 **10.5 s, exit 137**. The same with `--init` **0.5 s, exit 143**. `CMD ['echo','hi']` (single quotes) is stored as `/bin/sh -c`, fails with exit 127, and gets the BuildKit warning JSONArgsRecommended |
| 6. ENTRYPOINT + CMD | `steps/06-entrypoint-cmd` | `Hello, world`, then `Hello, Kubernetes` with an argument. `--entrypoint uname … -m` gives `x86_64`. Shell-form ENTRYPOINT prints `Hello,` and ignores arguments. Setting ENTRYPOINT on top of nginx:alpine resets the inherited CMD to `null` |
| 7. COPY vs ADD | `steps/07-copy-vs-add` | COPY keeps `site.tar.gz` as a file. ADD extracts it to `/add/site/index.html` |
| 8. USER | `steps/08-user` | `uid=10001(app)`. It can write in its home directory, but writing to `/etc` gives `Permission denied`. Plain alpine runs as uid 0 |
| 9. A real image | `steps/09-web` | `EXPOSE 80` alone publishes nothing (`docker port` is empty). `-p 127.0.0.1:8098:80` serves the copied page. nginx's STOPSIGNAL is SIGQUIT, and it stops in 0.7 s. The image is 69.1 MB |

## Safety

- Every image and container is named `dfb-…`. Cleanup removes exactly those and never prunes anything.
- The web container publishes on 127.0.0.1 only.
- The build cache that BuildKit keeps for these small images isn't removed. `docker buildx du` shows it if you want to look.
