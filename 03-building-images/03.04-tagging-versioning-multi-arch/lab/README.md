# Lab 03.04: Tagging, versioning and multi-architecture images

A tiny Go program that prints its version and the platform it runs on. You tag it, push it to a local registry, release a new version, and build one image for both amd64 and arm64.

## What it needs

- Linux with Docker (buildx is included with Docker Engine).
- Images: `golang:alpine`, `gcr.io/distroless/static-debian13:nonroot`, `registry:3` (about 65 MB) and `moby/buildkit:buildx-stable-1` (about 250 MB, used by the multi-platform builder). Missing ones are pulled, and `cleanup.sh` removes only the ones the lab pulled.
- Port 5001 free on 127.0.0.1 (set `TVM_PORT` to change it), plus `jq`, `curl` and `file`.
- Nothing is installed on your host. In particular, no QEMU emulators are registered: the arm64 image is cross-compiled.

## Run it

```bash
./lab.sh       # about 1 minute
./verify.sh    # 22 checks against results.txt
./cleanup.sh   # removes tvm-registry, its volume, the tvm-builder builder and all tvm images
```

## What I measured (3 runs, identical except build time 27–30 s)

| Step | Result |
|---|---|
| 1. Tags | `1.4.2`, `1.4`, `1` and `latest` are one image ID. The registry's `/v2/tvm/version/tags/list` returns all four, with one digest |
| 2. New release | after pushing 1.4.3, `latest`, `1.4` and `1` point to the new digest. `1.4.2` is unchanged. Pulling `latest` prints `version=1.4.3`. Pulling `@sha256:…` of 1.4.2 still prints `version=1.4.2` |
| 3. Rules | an uppercase repository name, a `+` in a tag, and a 129-character tag all give `invalid reference format`. OCI labels `version` and `revision` come from build args. The `sha-…` tag is the same image |
| 4. This machine | `x86_64`, Docker `linux/amd64`. The default builder offers `linux/amd64, linux/amd64/v2, linux/386`. `golang:alpine` on Docker Hub is an index of 8 Linux platforms |
| 5. Multi-arch | `buildx build --platform linux/amd64,linux/arm64 --push` in 27–30 s. The log shows `building on linux/amd64 for linux/arm64` (cross-compiled). The result is an `application/vnd.oci.image.index.v1+json` with linux/amd64, linux/arm64 and 2 attestation manifests |
| 6. Variants | `--platform linux/arm64` pulls an image reporting `linux/arm64`. Running it here fails with `exec format error`. `file` shows `ARM aarch64` vs `x86-64` |
