#!/usr/bin/env bash
# Removes the lab's containers (vol-*), the volumes it created (vol-*) and the
# vol-anon:1 image (unless --keep-image). Never runs docker volume prune.
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
for c in $(dk ps -a --format '{{.Names}}' | grep '^vol-'); do dk rm -f -v "$c" >/dev/null && echo "removed container $c (and its anonymous volumes)"; done
for v in $(dk volume ls -q --filter name=vol- | grep '^vol-'); do dk volume rm "$v" >/dev/null && echo "removed volume $v"; done
if [ "${1:-}" != "--keep-image" ]; then
  dk rmi vol-anon:1 >/dev/null 2>&1 && echo "removed image vol-anon:1"
  [ -f .pulled-alpine_latest ] && dk rmi alpine:latest && rm -f .pulled-alpine_latest
  [ -f .pulled-nginx_alpine ] && dk rmi nginx:alpine && rm -f .pulled-nginx_alpine
fi
rm -f results.txt
echo "cleanup done"
