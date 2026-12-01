# Lab 02.03: Registries & Image Management

**Needs:** Docker (with the buildx plugin, included in current Docker Engine/Desktop), `curl`, and two small images from Docker Hub: `busybox:1.37` and `registry:3`. Free; runs locally.
**Creates only:** container `rg-registry` (port `5001`), tags `localhost:5001/lab/busybox:{v1,copy}`, file `busybox.tar`.
**Never prunes.** `cleanup.sh` removes the registry container **and its anonymous volume** (`rm -v`), plus the images only if the lab pulled them.

```bash
./lab.sh                    # 9 steps
./verify.sh                 # 9 PASS/FAIL checks
./cleanup.sh
REG_PORT=5002 ./lab.sh      # if 5001 is busy (use the same REG_PORT for verify/cleanup)
```

| Step | What happens | Result on the test machine |
|---|---|---|
| 1 | `docker pull busybox:1.37` | Digest `sha256:a7dbc319…` |
| 2 | `ls --digests`, `inspect` | Architecture amd64, Os linux, 1 layer |
| 3 | `docker image history` | 1 layer, "BusyBox 1.37.0 (glibc), Debian 13", 4.42MB |
| 4 | pull again **by digest** | "Image is up to date", nothing downloaded |
| 5 | `docker buildx imagetools inspect` | OCI image index, 17 entries; `unknown/unknown` = attestation manifests |
| 6 | `registry:3` on localhost:5001 | `/v2/` returns 200 |
| 7 | tag + push; curl the catalog and tags | `{"repositories":["lab/busybox"]}`, tags `["v1"]` |
| 8 | pull back; then `buildx imagetools create` copy | **Same image ID** `30ecbe15…`, but a **new** manifest digest `dfc97384…` (single-platform push). The imagetools copy keeps `a7dbc319…`. |
| 9 | save → rmi → load | Same image ID returns |

## The lesson from step 8
A digest identifies a **manifest**, not the files inside it. Docker Hub's digest is for the multi-platform index. Pushing your local single-platform copy writes a new manifest (Docker's v2 manifest format), so the registry reports a new digest for identical content. To compare content, use the image ID or layer digests. To copy an image with its digest intact, use `docker buildx imagetools create`.

## Tested
2026-11-27 on Ubuntu 24.04.5, Docker Engine 29.10.1, buildx v0.39.1: 9 passed, 0 failed, run 3 times. The first cleanup version left `registry:3`'s anonymous volume behind; it now uses `docker rm -v`, and a re-test left zero volumes. Your other containers, images and volumes are untouched.
