#!/usr/bin/env bash
# Lesson 19.03 lab: GitOps by hand. A local git repository holds the desired state (a Kustomize
# directory); a tiny reconciler loop (reconcile.sh, every 5 s) applies it with pruning. Measured:
# deploying by commit, self-healing drift, pruning a file deleted from git, rolling back with
# git revert, and what happens to drift when the reconciler stops. Argo CD and Flux do this properly.
# Creates the kind cluster "gops1" (1 control plane + 1 worker) and a git repository in work/repo.
# No ports published; nothing is pushed anywhere.
# Needs: docker, kind, kubectl, jq, git on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq git; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
R=$W/repo
replicas() { k -n shop get deploy web -o jsonpath='{.spec.replicas}' 2>/dev/null; }
waitfor() { local t0=$(date +%s); for _ in $(seq 60); do eval "$1" && break; sleep 1; done; echo $(( $(date +%s) - t0 )); }
commit() { git -C "$R" add -A >/dev/null; git -C "$R" commit -q -m "$1"; }

for img in nginx:alpine "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name gops1 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name gops1 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine --name gops1 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
k create ns shop >/dev/null; for _ in $(seq 30); do k -n shop get sa default >/dev/null 2>&1 && break; sleep 1; done

step "1. The repository is the source of truth"
git init -q -b main "$R"; git -C "$R" config user.name "lab"; git -C "$R" config user.email "lab@example.test"
cp -r "$K8S/app" "$R/app"; commit "initial: web with 1 replica and feature flags"
nohup "$LAB/reconcile.sh" "$R" 5 "$W/sync.log" >/dev/null 2>&1 & echo $! > "$W/reconciler.pid"
rec first_sync_seconds "$(waitfor '[ "$(replicas)" = 1 ]')"
k -n shop rollout status deploy/web --timeout=120s >/dev/null
rec objects_in_cluster "$(k -n shop get deploy,svc,cm -l app.kubernetes.io/part-of=shop --no-headers | awk '{print $1}' | sed 's#.*/##' | sort | paste -sd,)"

step "2. Deploying by commit"
sed -i 's/replicas: 1/replicas: 3/' "$R/app/deployment.yaml"; commit "scale web to 3"
rec commit_to_cluster_seconds "$(waitfor '[ "$(replicas)" = 3 ]')"
k -n shop rollout status deploy/web --timeout=120s >/dev/null
rec ready_after_commit "$(k -n shop get deploy web -o jsonpath='{.status.readyReplicas}')"

step "3. Drift and self-healing"
k -n shop scale deploy web --replicas=1 >/dev/null
rec drift_seen_by_diff "$(k diff -k "$R/app" >/dev/null 2>&1; echo exit=$?)"
rec self_heal_seconds "$(waitfor '[ "$(replicas)" = 3 ]')"
sleep 6; rec diff_after_heal "$(k diff -k "$R/app" >/dev/null 2>&1; echo exit=$?)"

step "4. Deleting from git prunes the cluster"
git -C "$R" rm -q app/configmap.yaml; sed -i 's/, configmap.yaml//' "$R/app/kustomization.yaml"; commit "remove feature flags"
rec prune_seconds "$(waitfor '! k -n shop get cm feature-flags >/dev/null 2>&1')"
rec configmap_after_prune "$(k -n shop get cm feature-flags --no-headers 2>/dev/null | wc -l)"

step "5. Rolling back with git revert"
git -C "$R" revert --no-edit HEAD >/dev/null
rec revert_seconds "$(waitfor 'k -n shop get cm feature-flags >/dev/null 2>&1')"
rec git_log_count "$(git -C "$R" log --oneline | wc -l)"
rec last_commit "$(git -C "$R" log -1 --format=%s)"

step "6. Without the reconciler"
kill "$(cat "$W/reconciler.pid")" 2>/dev/null; rm -f "$W/reconciler.pid"; sleep 2
k -n shop scale deploy web --replicas=1 >/dev/null; sleep 12
rec drift_without_reconciler "$(replicas)"
rec sync_lines "$(grep -c ' sync ' "$W/sync.log")"
rec sync_errors "$(grep -c ' error ' "$W/sync.log" || true)"

echo; echo "results in $OUT"
