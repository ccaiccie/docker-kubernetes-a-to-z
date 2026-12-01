#!/usr/bin/env bash
# Removes ONLY lc-* containers, and the alpine image only if lab.sh pulled it. Never prunes.
set -uo pipefail
cd "$(dirname "$0")"
ids=$(docker ps -aq --filter name=^lc-); [ -n "$ids" ] && docker rm -f $ids >/dev/null
if [ -f .pulled-alpine ]; then docker rmi alpine >/dev/null 2>&1 && echo "removed alpine (pulled by the lab)"; rm -f .pulled-alpine; fi
rm -f results.txt
echo "left over lc-* containers: $(docker ps -aq --filter name=^lc- | wc -l)"
