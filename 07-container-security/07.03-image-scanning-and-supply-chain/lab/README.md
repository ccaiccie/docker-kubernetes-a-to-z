# Lab 07.03: Image scanning and the supply chain

Scans images for known vulnerabilities and leaked secrets with Trivy, generates an SBOM and provenance with BuildKit, and signs and verifies an image with cosign, all on your own machine. Nothing is uploaded to a public service: Trivy scans `docker save` tarballs (it never gets the Docker socket), and cosign runs on an internal Docker network with an offline signing configuration.

## What it needs

- Linux with Docker and buildx, plus `curl` and `jq`.
- Images (pulled if missing, removed by `./cleanup.sh` only if the lab pulled them): `aquasec/trivy:latest`, `ghcr.io/sigstore/cosign/cosign:latest`, `docker/buildkit-syft-scanner:stable-1`, `alpine:latest`, `alpine:3.24`, `golang:alpine`, `gcr.io/distroless/static-debian13:nonroot`, `registry:3`, `moby/buildkit:buildx-stable-1`.
- Trivy downloads its vulnerability database on the first scan (kept in the volume `sc-trivy-cache`).
- Port 5002 free on 127.0.0.1 (the lab's registry).

## Run it

```bash
./lab.sh       # ~1.5 min the first time (database download), then ~1 min
./verify.sh    # 24 checks against results.txt
./cleanup.sh   # registry, network, builder, lab images, work/, Trivy cache
```

Vulnerability counts change as the database is updated and as base images are rebuilt, so your numbers will differ from mine. `verify.sh` checks that the results are consistent (for example, that the CI gate's exit code matches the number of critical findings), not that they match exactly.

## What I measured (3 runs, identical; database of 2026-11-28, Trivy 0.76.2)

| Step | Result |
|---|---|
| 1. scans | my `alpine:latest` (pulled 2025-05-30, Alpine 3.22.0): 126 findings, 2 critical, 24 high. `alpine:3.24` (3.24.4): 11, 0 critical/high. `golang:alpine`: 11. distroless static (Debian 13.8): 0 |
| 2. CI gate (`--exit-code 1 --severity CRITICAL`) | stale alpine:latest exits 1; alpine:3.24 and distroless exit 0 |
| 3. secret scan | a fake GitHub-format token deleted in a later layer: found at `/tmp/token.txt`, rule github-pat, CRITICAL |
| 4. SBOM + provenance | SPDX SBOM with 9 packages (base-files, ca-certificates, media-types, netbase, sbom, scapp, stdlib, tzdata, tzdata-legacy). Provenance: frontend dockerfile.v0, bases golang:alpine and distroless |
| 5. signing | key pair created; cosign's default mode tried to reach tuf-repo-cdn.sigstore.dev (blocked by the internal network); with the offline config: verified by digest and by tag; a different key fails |
| 6. moved tag | the tag now points to an unsigned image: verification by tag fails; the original digest still verifies |

## Experiment

- Scan an image you run in production: `docker save -o img.tar <image>` then the same `trivy image --input` command.
- Add `--ignore-unfixed` and compare the counts.
- Rebuild `app/` on `alpine:3.24` instead of distroless and compare the SBOM and the scan.
