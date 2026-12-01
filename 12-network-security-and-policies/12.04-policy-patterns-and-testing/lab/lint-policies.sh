#!/usr/bin/env bash
# For namespace $1 (default shop): how many pods each NetworkPolicy's podSelector selects, and
# which pods no policy selects. Handles matchLabels only (not matchExpressions).
cd "$(dirname "$0")"; export KUBECONFIG=${KUBECONFIG:-$PWD/work/kubeconfig}
NS=${1:-shop}
PODS=$(kubectl -n "$NS" get pods -o json | jq -c '[.items[] | {n: .metadata.name, l: (.metadata.labels // {})}]')
kubectl -n "$NS" get networkpolicy -o json | jq -r --argjson pods "$PODS" '
  def sel($m): [$pods[] | select(. as $p | $m | to_entries | all(.value == $p.l[.key])) | .n];
  ([.items[] | {name: .metadata.name, m: (.spec.podSelector.matchLabels // {})}]) as $pol
  | ($pol[] | "policy \(.name) selects \(sel(.m) | length) pod(s)"),
    "not selected by any policy: \([$pods[].n] - ([$pol[] | sel(.m)[]]) | if length == 0 then "none" else join(",") end)"'
