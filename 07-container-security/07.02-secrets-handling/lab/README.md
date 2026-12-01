# Lab 07.02: Secrets handling

Plants a random, lab-only token and measures every place it leaks: `ENV`, a build argument, a file deleted in a later layer, the build context, `docker run -e`, and logs. It then shows the fixes: a build secret, `.dockerignore`, and a secret file mounted at run time.

## What it needs

- Linux with Docker (BuildKit, the default builder).
- Image: `alpine:latest` (pulled if missing, removed by cleanup only if the lab pulled it). Every image the lab builds is named `sec-*` and carries the label `course.lab=sec`.
- No ports are published.

## Run it

```bash
./lab.sh       # about 30 seconds
./verify.sh    # 26 checks against results.txt
./cleanup.sh   # removes sec-* containers, the lab's images and work/ (with the token)
```

## Files

- `dockerfiles/Dockerfile.env`: `ENV API_TOKEN=$TOKEN` (anti-pattern)
- `dockerfiles/Dockerfile.arg`: `ARG TOKEN` used by `RUN` (anti-pattern)
- `dockerfiles/Dockerfile.rm`: `COPY token.txt`, then `rm` in the next layer (anti-pattern)
- `dockerfiles/Dockerfile.ctx`: `COPY . .` with a `.env` file in the context (anti-pattern, then fixed with `.dockerignore`)
- `dockerfiles/Dockerfile.secret`: `RUN --mount=type=secret,id=token` (the fix)

## What I measured (3 runs, identical)

| Step | Result |
|---|---|
| 1. ENV | token in `docker image inspect`, in every container's environment, and in 2 files of `docker save` (the image config JSON) |
| 2. ARG | token in `docker history --no-trunc`, on the line `RUN \|1 TOKEN=…` |
| 3. rm in a later layer | file gone from the final filesystem, but the token is still in 1 layer tarball (3 layers) |
| 4. build context | `COPY . .` copied `.env`; with `.dockerignore` only `.dockerignore` and `app.sh`; token in 0 files |
| 5. build secret | "token available during build: yes"; not in the image, not in history, in 0 saved files; the build fails without the secret |
| 6. run time | `-e`: in `docker inspect`, `/proc/1/environ` and every child process. Mounted file: not in inspect, not in the environment, readable by the app |
| 7. logs | an app that prints its configuration puts the token in `docker logs` |
| 8. build checks | `docker build --check`: 2 SecretsUsedInArgOrEnv warnings for the ENV file, 1 for the ARG file, 0 for the secret and rm files |

## Experiment

- Run `docker history --no-trunc` on an image you pushed recently and read every line.
- Use `--secret id=token,env=API_TOKEN` instead of `src=`.
- Rewrite the `rm` example as a multi-stage build and check the final image's layers.
