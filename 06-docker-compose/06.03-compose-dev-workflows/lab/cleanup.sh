#!/usr/bin/env bash
# Removes projects dw and dw-prod, the dw-web and dw-api images and the old
# dw-api image left by the watch rebuild (unless --keep-image). Base images are
# removed only if lab.sh pulled them. Restores the files the lab edits.
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
dk compose --project-directory "$PWD/app" -p dw-prod -f "$PWD/app/compose.yaml" -f "$PWD/app/compose.prod.yaml" down --remove-orphans >/dev/null 2>&1 && echo "compose project dw-prod removed"
dk compose --project-directory "$PWD/app" --profile debug --profile test down --remove-orphans >/dev/null 2>&1 && echo "compose project dw removed"
sed -i 's/Version: two/Version: one/' app/web/site/index.html
sed -i 's/^const version = "v2"$/const version = "v1"/' app/api/main.go
sed -i '/^Edited during the lab\.$/d' app/web/site/NOTES.md
# Images replaced by a rebuild lose their tag but keep Compose's project label: remove only those.
for p in dw dw-prod; do for id in $(dk images --filter dangling=true --filter "label=com.docker.compose.project=$p" -q); do dk rmi "$id" >/dev/null 2>&1 && echo "removed an untagged $p image"; done; done
rm -f .old-api-image
if [ "${1:-}" != "--keep-image" ]; then
  for i in dw-web dw-api dw-web:prod dw-api:prod; do dk rmi "$i" >/dev/null 2>&1 && echo "removed image $i"; done
  for f in .pulled-*; do [ -f "$f" ] || continue; img=${f#.pulled-}; img=${img/_/:}; dk rmi "$img" >/dev/null 2>&1 && echo "removed $img"; rm -f "$f"; done
fi
rm -f results.txt .up.log .watch.log
echo "cleanup done"
