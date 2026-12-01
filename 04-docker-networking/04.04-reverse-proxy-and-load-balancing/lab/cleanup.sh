#!/usr/bin/env bash
# Removes the lab's containers and network (rp-*) and the generated certs
# (unless --keep-certs). Base images are removed only if lab.sh pulled them. Nothing is pruned.
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
for c in $(dk ps -a --format '{{.Names}}' | grep '^rp-'); do dk rm -f "$c" >/dev/null && echo "removed container $c"; done
for n in $(dk network ls --format '{{.Name}}' | grep '^rp-'); do dk network rm "$n" >/dev/null && echo "removed network $n"; done
if [ "${1:-}" != "--keep-certs" ]; then
  rm -rf certs
  [ -f .pulled-nginx_alpine ] && dk rmi nginx:alpine && rm -f .pulled-nginx_alpine
  [ -f .pulled-traefik_v3 ] && dk rmi traefik:v3 && rm -f .pulled-traefik_v3
fi
rm -f results.txt
echo "cleanup done"
