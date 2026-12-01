#!/usr/bin/env bash
# Removes ONLY what lab.sh created. Never runs prune.
set -uo pipefail
docker rm -f web hello 2>/dev/null
docker rmi nginx:alpine hello-world 2>/dev/null || echo "(images in use elsewhere or already removed, left in place)"
docker ps -a --filter name=^web$ --filter name=^hello$ --format '{{.Names}}' | grep -q . && echo "leftover containers!" || echo "cleanup done"
