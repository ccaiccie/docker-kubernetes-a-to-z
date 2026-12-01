#!/usr/bin/env bash
# Removes db-* containers, db-* volumes and ./work (backups and the lab-only password).
# postgres:15-alpine is removed only if lab.sh pulled it. Never prunes.
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
for c in $(dk ps -a --format '{{.Names}}' | grep '^db-'); do dk rm -f -v "$c" >/dev/null && echo "removed container $c"; done
for v in $(dk volume ls -q --filter name=db- | grep '^db-'); do dk volume rm "$v" >/dev/null && echo "removed volume $v"; done
rm -rf work results.txt
if [ "${1:-}" != "--keep-image" ] && [ -f .pulled-postgres ]; then dk rmi postgres:15-alpine && rm -f .pulled-postgres; fi
echo "cleanup done"
