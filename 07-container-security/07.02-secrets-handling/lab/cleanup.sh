#!/usr/bin/env bash
# Removes the lab's containers (sec-*), every image it built (label course.lab=sec)
# and work/ (which holds the lab-only token). alpine is removed only if lab.sh
# pulled it (lab.sh calls this with --keep-base before it starts).
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
for c in $(dk ps -a --format '{{.Names}}' | grep '^sec-'); do dk rm -f "$c" >/dev/null && echo "removed container $c"; done
ids=$(dk images -a --filter label=course.lab=sec -q | sort -u)
[ -n "$ids" ] && dk rmi -f $ids >/dev/null && echo "removed $(echo "$ids" | wc -l) lab images"
if [ "${1:-}" != "--keep-base" ] && [ -f .pulled-alpine_latest ]; then dk rmi alpine:latest >/dev/null && rm -f .pulled-alpine_latest && echo "removed alpine:latest"; fi
rm -rf work results.txt
echo "cleanup done"
