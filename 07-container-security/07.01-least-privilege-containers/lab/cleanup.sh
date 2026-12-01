#!/usr/bin/env bash
# Removes the lab's containers (lp-*), its images (label course.lab=lp, unless
# --keep-image) and work/. Base images are removed only if lab.sh pulled them.
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
for c in $(dk ps -a --format '{{.Names}}' | grep '^lp-'); do dk rm -f "$c" >/dev/null && echo "removed container $c"; done
# work/ holds a file created by root inside a container; remove it the same way.
[ -d work ] && dk run --rm -v "$PWD/work:/out" alpine:latest sh -c 'rm -rf /out/*' && rmdir work && echo "removed work/"
if [ "${1:-}" != "--keep-image" ]; then
  ids=$(dk images -a --filter label=course.lab=lp -q | sort -u)
  [ -n "$ids" ] && dk rmi -f $ids >/dev/null && echo "removed $(echo "$ids" | wc -l) lab images"
  for f in .pulled-*; do [ -f "$f" ] || continue; img=${f#.pulled-}; img=${img/_/:}; dk rmi "$img" >/dev/null 2>&1 && echo "removed $img"; rm -f "$f"; done
fi
rm -f results.txt
echo "cleanup done"
