#!/usr/bin/env bash
# Removes the lab's containers and networks (dns-*). Base images are removed only if
# lab.sh pulled them. Nothing is pruned.
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
for c in $(dk ps -a --format '{{.Names}}' | grep '^dns-'); do dk rm -f "$c" >/dev/null && echo "removed container $c"; done
for n in $(dk network ls --format '{{.Name}}' | grep '^dns-'); do dk network rm "$n" >/dev/null && echo "removed network $n"; done
[ -f .pulled-alpine_latest ] && dk rmi alpine:latest && rm -f .pulled-alpine_latest
[ -f .pulled-nginx_alpine ] && dk rmi nginx:alpine && rm -f .pulled-nginx_alpine
rm -f results.txt .hits
echo "cleanup done"
