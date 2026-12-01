#!/usr/bin/env bash
# Removes the lab's containers (dfb-*) and images (dfb-*:1). Base images are removed
# only if lab.sh pulled them. Nothing is pruned.
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
for c in $(dk ps -a --format '{{.Names}}' | grep '^dfb-'); do dk rm -f "$c" >/dev/null && echo "removed container $c"; done
imgs=$(dk images --format '{{.Repository}}:{{.Tag}}' | grep '^dfb-[a-z]*:1$' || true)
[ -n "$imgs" ] && dk rmi $imgs >/dev/null && echo "removed $(echo "$imgs" | wc -l) images"
[ -f .pulled-alpine_latest ] && dk rmi alpine:latest && rm -f .pulled-alpine_latest
[ -f .pulled-nginx_alpine ] && dk rmi nginx:alpine && rm -f .pulled-nginx_alpine
rm -f results.txt build-*.log steps/07-copy-vs-add/site.tar.gz
echo "cleanup done"
