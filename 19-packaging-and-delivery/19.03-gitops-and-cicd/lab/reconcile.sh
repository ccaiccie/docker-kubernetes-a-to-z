#!/usr/bin/env bash
# A minimal GitOps reconciler, for teaching only: every INTERVAL seconds, read the desired state from
# the git repository's main branch and apply it, pruning objects labelled part-of=shop that are no
# longer in git. Logs one line per sync. Argo CD and Flux do this (and much more) as controllers.
REPO=$1; INTERVAL=${2:-5}; LOG=$3
while true; do
  rev=$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null)
  if out=$(kubectl apply -k "$REPO/app" --prune -l app.kubernetes.io/part-of=shop \
        --prune-allowlist=core/v1/ConfigMap --prune-allowlist=core/v1/Service --prune-allowlist=apps/v1/Deployment 2>&1); then
    changed=$(echo "$out" | grep -c -v ' unchanged$' || true)
    echo "$(date +%s) sync rev=$rev changed=$changed $(echo "$out" | grep -v ' unchanged$' | tr '\n' ';')" >> "$LOG"
  else echo "$(date +%s) sync rev=$rev error $(echo "$out" | tr '\n' ' ')" >> "$LOG"; fi
  sleep "$INTERVAL"
done
