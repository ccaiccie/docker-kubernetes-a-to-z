#!/usr/bin/env bash
# Removes only what lab.sh created or pulled. Never prunes.
set -uo pipefail
cd "$(dirname "$0")"; REG_PORT="${REG_PORT:-5001}"
docker rm -f -v rg-registry >/dev/null 2>&1   # -v: also remove its anonymous /var/lib/registry volume
docker rmi "localhost:$REG_PORT/lab/busybox:v1" >/dev/null 2>&1
if [ -f .pulled-images ]; then while read -r i; do [ -n "$i" ] && docker rmi "$i" >/dev/null 2>&1 && echo "removed $i"; done < .pulled-images; fi
if grep -q '^busybox:' .pulled-images 2>/dev/null; then
  docker images --digests busybox --format '{{.Repository}}@{{.Digest}} {{.Tag}}' | awk '$2=="<none>"{print $1}' | xargs -r docker rmi >/dev/null 2>&1
fi
rm -f busybox.tar results.txt .pulled-images
echo "cleanup done"
