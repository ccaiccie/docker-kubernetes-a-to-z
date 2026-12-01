# Lab 03.03: Multi-stage builds and small images

One small Go web server (standard library only, so the build downloads nothing) built five ways: a single-stage image, then one multi-stage Dockerfile with a build stage, a test stage and three runtime stages (alpine, scratch and distroless).

## What it needs

- Linux with Docker (BuildKit, the default builder).
- The images `golang:alpine` (about 250 MB), `alpine:latest` and `gcr.io/distroless/static-debian13:nonroot` (about 2 MB). `lab.sh` pulls any that are missing, and `cleanup.sh` removes only the ones it pulled.
- Port 8099 free on 127.0.0.1. Set `MSS_PORT` to use another port.

## Run it

```bash
./lab.sh       # about 2 minutes
./verify.sh    # 23 checks against results.txt
./cleanup.sh   # removes the mss-* images and the mss-web container
```

## What I measured (identical on 3 runs)

| | single-stage | multi-stage → alpine | → distroless static | → scratch |
|---|---|---|---|---|
| Image size | **347.7 MB** | 14.2 MB | **8.2 MB** | 5.8 MB |
| Files in the container | 17,770 | 426 | 1,302 (mostly tzdata) | 7 (1 from the image, 6 Docker adds to every container) |
| Shell | yes | yes | **no** | no |
| Runs as | uid 0 (root) | uid 65532 | uid 65532 (built into the image) | uid 65532 |
| Source code inside | go.mod, main.go, main_test.go | none | none | none |
| CA certificates, /etc/passwd, /tmp | yes | yes | yes | **missing** |
| Time zone data | not checked | missing | present | missing |

Also measured:
- **Binary size:** stripping with `-trimpath -ldflags="-s -w"` shrank it from 8,421 KB to 5,704 KB. `ldd` reports a static binary (`CGO_ENABLED=0`).
- **Stages:** building the default (last) stage skipped the `test` stage entirely. `--target test` ran `go test`: `--- PASS`.
- **Debugging distroless:** `docker exec mss-web sh` fails (`exec: "sh": executable file not found in $PATH`). A throwaway alpine container joined to the server's PID namespace saw `/app/server` as PID 1, user 65532. One joined to its network namespace fetched `/healthz` → `ok`.

## Files

- `app/main.go`, `app/main_test.go`, `app/go.mod`: the server and its test
- `app/Dockerfile.single`: the single-stage version
- `app/Dockerfile`: the multi-stage version (stages `build`, `test`, `runtime-alpine`, `runtime-scratch`, `runtime-distroless`)
