#!/usr/bin/env bash
# Removes the bm-* containers and ./work (including root-owned files, removed via a
# throwaway container). Base images are removed only if lab.sh pulled them.
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
for c in $(dk ps -a --format '{{.Names}}' | grep '^bm-'); do dk rm -f "$c" >/dev/null && echo "removed container $c"; done
if [ -d work ]; then
  dk run --rm -v "$PWD/work:/work" alpine:latest sh -c 'rm -rf /work/* /work/.[!.]* 2>/dev/null; true'
  rmdir work 2>/dev/null && echo "removed ./work"
fi
if [ "${1:-}" != "--keep-image" ]; then
  [ -f .pulled-alpine_latest ] && dk rmi alpine:latest && rm -f .pulled-alpine_latest
  [ -f .pulled-nginx_alpine ] && dk rmi nginx:alpine && rm -f .pulled-nginx_alpine
fi
rm -f results.txt
echo "cleanup done"
