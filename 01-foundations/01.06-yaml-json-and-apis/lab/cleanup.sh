#!/usr/bin/env bash
# Stops the toy API and removes the lab container. Removes alpine:latest only if lab.sh pulled it.
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
if [ -f .toy_api.pid ]; then
  pid=$(cat .toy_api.pid)
  if ps -p "$pid" -o args= 2>/dev/null | grep -q toy_api.py; then kill "$pid" && echo "stopped toy API (pid $pid)"; fi
  rm -f .toy_api.pid
fi
if dk container inspect yja-api-demo >/dev/null 2>&1; then dk rm -f yja-api-demo >/dev/null && echo "removed container yja-api-demo"; fi
if [ -f .pulled-alpine ]; then dk rmi alpine:latest && rm -f .pulled-alpine; fi
rm -f results.txt toy_api.log
echo "cleanup done"
