#!/usr/bin/env bash
# Removes the lab's container (mss-web) and images (mss-*). Base images are removed
# only if lab.sh pulled them. Nothing is pruned.
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
for c in $(dk ps -a --format '{{.Names}}' | grep '^mss-'); do dk rm -f "$c" >/dev/null && echo "removed container $c"; done
imgs=$(dk images --format '{{.Repository}}:{{.Tag}}' | grep '^mss-' || true)
[ -n "$imgs" ] && dk rmi $imgs >/dev/null && echo "removed $(echo "$imgs" | wc -l) images"
for m in .pulled-*; do [ -f "$m" ] || continue
  case $m in .pulled-golang_alpine) dk rmi golang:alpine;; .pulled-alpine_latest) dk rmi alpine:latest;;
             .pulled-gcr.io_distroless_static-debian13_nonroot) dk rmi gcr.io/distroless/static-debian13:nonroot;; esac
  rm -f "$m"; done
rm -rf results.txt logs work-app
echo "cleanup done"
