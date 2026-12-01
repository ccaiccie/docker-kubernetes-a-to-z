#!/usr/bin/env bash
# Removes projects ms and ms-race (containers, networks, volumes), the ms-api
# image (unless --keep-image) and the generated password. Base images are
# removed only if lab.sh pulled them.
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
[ -f app/secrets/db_password.txt ] || { mkdir -p app/secrets; echo x > app/secrets/db_password.txt; }
dk compose --project-directory "$PWD/app" -f "$PWD/app/compose.race.yaml" down -v --remove-orphans >/dev/null 2>&1 && echo "compose project ms-race removed"
dk compose --project-directory "$PWD/app" down -v --remove-orphans >/dev/null 2>&1 && echo "compose project ms removed"
if [ "${1:-}" != "--keep-image" ]; then
  dk rmi ms-api >/dev/null 2>&1 && echo "removed image ms-api"
  for f in .pulled-*; do [ -f "$f" ] || continue; img=${f#.pulled-}; img=${img/_/:}; img=${img/library_/}; dk rmi "$img" >/dev/null 2>&1 && echo "removed $img"; rm -f "$f"; done
  rm -rf app/secrets
fi
rm -f results.txt .up.log
echo "cleanup done"
