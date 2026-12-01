#!/usr/bin/env bash
# Runs "docker compose down -v" for project cb and removes the cb-api image
# (unless --keep-image). Base images are removed only if lab.sh pulled them.
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
dk compose --project-directory "$PWD/app" down -v --remove-orphans >/dev/null 2>&1 && echo "compose project cb removed"
[ -f .compose.yaml.orig ] && cp .compose.yaml.orig app/compose.yaml && rm -f .compose.yaml.orig
if [ "${1:-}" != "--keep-image" ]; then
  dk rmi cb-api >/dev/null 2>&1 && echo "removed image cb-api"
  for i in nginx_alpine golang_alpine alpine_latest; do [ -f ".pulled-$i" ] && dk rmi "$(echo $i | sed 's/_/:/')" && rm -f ".pulled-$i"; done
fi
rm -f results.txt .up.log
echo "cleanup done"
