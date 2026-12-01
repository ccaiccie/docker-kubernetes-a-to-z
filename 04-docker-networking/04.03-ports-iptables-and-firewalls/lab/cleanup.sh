#!/usr/bin/env bash
# Removes the lab's containers and network (pp-*) and the pp-fwtools image
# (unless --keep-image). Base images are removed only if lab.sh pulled them. Nothing is pruned.
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
for c in $(dk ps -a --format '{{.Names}}' | grep '^pp-'); do dk rm -f "$c" >/dev/null && echo "removed container $c"; done
for n in $(dk network ls --format '{{.Name}}' | grep '^pp-'); do dk network rm "$n" >/dev/null && echo "removed network $n"; done
[ "${1:-}" = "--keep-image" ] || { dk rmi pp-fwtools:1 >/dev/null 2>&1 && echo "removed image pp-fwtools:1"; }
if [ "${1:-}" != "--keep-image" ]; then
  [ -f .pulled-alpine_latest ] && dk rmi alpine:latest && rm -f .pulled-alpine_latest
  [ -f .pulled-nginx_alpine ] && dk rmi nginx:alpine && rm -f .pulled-nginx_alpine
fi
rm -f results.txt
echo "cleanup done"
