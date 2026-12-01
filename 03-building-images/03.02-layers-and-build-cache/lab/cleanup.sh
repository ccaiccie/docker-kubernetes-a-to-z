#!/usr/bin/env bash
# Removes the lab's containers (lbc-*), images (lbc-*:1), work/ and logs/.
# Base images are removed only if lab.sh pulled them. Nothing is pruned.
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
for c in $(dk ps -a --format '{{.Names}}' | grep '^lbc-'); do dk rm -f "$c" >/dev/null && echo "removed container $c"; done
imgs=$(dk images --format '{{.Repository}}:{{.Tag}}' | grep '^lbc-[a-z0-9]*:1$' || true)
[ -n "$imgs" ] && dk rmi $imgs >/dev/null && echo "removed $(echo "$imgs" | wc -l) images"
# A rebuild moves the tag and leaves the previous image untagged; every lab build carries this label.
ids=$(dk images -a --filter label=course.lab=lbc -q | sort -u)
[ -n "$ids" ] && dk rmi -f $ids >/dev/null && echo "removed $(echo "$ids" | wc -l) untagged lab images"
[ -f .pulled-alpine_latest ] && dk rmi alpine:latest && rm -f .pulled-alpine_latest
[ -f .pulled-nginx_alpine ] && dk rmi nginx:alpine && rm -f .pulled-nginx_alpine
rm -rf work logs results.txt
echo "cleanup done (BuildKit's cache stays; see: docker buildx du)"
