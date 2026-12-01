#!/usr/bin/env bash
# Runs every line of k8s/expected.txt (from-pod host port open|closed) in namespace shop and
# prints one line per test plus a summary. Exit code 0 only if every test matches.
cd "$(dirname "$0")"; export KUBECONFIG=${KUBECONFIG:-$PWD/work/kubeconfig}
pass=0; total=0
while read -r from host port expect; do
  case $from in ''|\#*) continue;; esac
  got=$(kubectl -n shop exec "$from" -c c -- sh -c "nc -z -w 3 $host $port && echo open || echo closed" 2>/dev/null | tail -1)
  total=$((total+1)); if [ "$got" = "$expect" ]; then pass=$((pass+1)); echo "ok    $from -> $host:$port $got"; else echo "FAIL  $from -> $host:$port expected $expect, got $got"; fi
done < k8s/expected.txt
echo "$pass/$total as expected"; [ "$pass" = "$total" ]
