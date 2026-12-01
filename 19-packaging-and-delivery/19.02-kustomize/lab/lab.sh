#!/usr/bin/env bash
# Lesson 19.02 lab: Kustomize, built into kubectl. A base and two overlays (dev, prod): name prefixes,
# namespaces, labels that reach selectors, image overrides, replica counts, a strategic merge patch,
# a ConfigMap generator with content hashes, kubectl diff -k, a config change that rolls pods, the
# old ConfigMaps it leaves behind, and delete -k.
# Creates the kind cluster "kz1" (1 control plane + 1 worker). No ports published.
# Needs: docker, kind, kubectl, jq on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
y() { kubectl kustomize "$1"; }

for img in nginx:alpine "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
cp -r "$K8S" "$W/k8s"   # a copy we can edit in step 4
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"

step "1. Building without a cluster"
rec kustomize_version "$(kubectl version --client 2>/dev/null | awk '/Kustomize/{print $3}')"
y "$K8S/overlays/prod" | cat > "$W/prod.yaml"; y "$K8S/overlays/dev" | cat > "$W/dev.yaml"
rec prod_names "$(grep -E '^  name: ' "$W/prod.yaml" | awk '{print $2}' | sed 's/-[a-z0-9]\{10\}$/-<hash>/' | sort | paste -sd,)"
rec prod_namespace "$(grep -E '^  namespace: ' "$W/prod.yaml" | sort -u | awk '{print $2}')"
CM=$(grep -E '^  name: prod-web-settings-' "$W/prod.yaml" | awk '{print $2}')
rec deployment_refs_hashed_cm "$(grep -c "name: $CM" "$W/prod.yaml")"
rec prod_image "$(grep 'image:' "$W/prod.yaml" | awk '{print $2}')"
rec prod_replicas "$(grep 'replicas:' "$W/prod.yaml" | awk '{print $2}')"
rec selector_has_env "$(awk '/matchLabels:/{f=1} f&&/env:/{print $2; exit}' "$W/prod.yaml")"
rec prod_patch "$(grep -A1 'limits:' "$W/prod.yaml" | tail -1 | tr -d ' ')"
rec dev_log_level "$(grep 'LOG_LEVEL' "$W/dev.yaml" | awk '{print $2}')"
rec dev_greeting "$(grep 'GREETING' "$W/dev.yaml" | awk '{print $2}')"
rec dev_replicas "$(grep 'replicas:' "$W/dev.yaml" | awk '{print $2}')"
rec dev_cm_differs "$( [ "$(grep -E '^  name: dev-web-settings-' "$W/dev.yaml" | awk '{print $2}' | sed 's/^dev-//')" != "$(echo "$CM" | sed 's/^prod-//')" ] && echo yes || echo no)"

step "2. Applying both overlays"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name kz1 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name kz1 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine --name kz1 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
k create ns dev >/dev/null; k create ns prod >/dev/null
for ns in dev prod; do for _ in $(seq 30); do k -n $ns get sa default >/dev/null 2>&1 && break; sleep 1; done; done
k apply -k "$W/k8s/overlays/dev" >/dev/null; k apply -k "$W/k8s/overlays/prod" >/dev/null
k -n dev rollout status deploy/dev-web --timeout=120s >/dev/null; k -n prod rollout status deploy/prod-web --timeout=180s >/dev/null
rec dev_ready "$(k -n dev get deploy dev-web -o jsonpath='{.status.readyReplicas}')"
rec prod_ready "$(k -n prod get deploy prod-web -o jsonpath='{.status.readyReplicas}')"
rec prod_env_in_pod "$(k -n prod exec deploy/prod-web -- printenv GREETING LOG_LEVEL | paste -sd' ')"
rec diff_unchanged "$(k diff -k "$W/k8s/overlays/prod" >/dev/null 2>&1; echo exit=$?)"

step "3. A config change"
sed -i 's/GREETING=hello/GREETING=hi/' "$W/k8s/base/kustomization.yaml"
k diff -k "$W/k8s/overlays/prod" 2>/dev/null | cat > "$W/diff.txt" || true
rec diff_exit_changed "$(k diff -k "$W/k8s/overlays/prod" >/dev/null 2>&1; echo exit=$?)"
rec diff_mentions "$(grep -c -E '^\+ *name: prod-web-settings-' "$W/diff.txt")"
RS1=$(k -n prod get deploy prod-web -o jsonpath='{.metadata.annotations.deployment\.kubernetes\.io/revision}')
k apply -k "$W/k8s/overlays/prod" >/dev/null; k -n prod rollout status deploy/prod-web --timeout=180s >/dev/null
RS2=$(k -n prod get deploy prod-web -o jsonpath='{.metadata.annotations.deployment\.kubernetes\.io/revision}')
rec revision_change "$RS1 -> $RS2"
rec new_greeting_in_pod "$(k -n prod exec deploy/prod-web -- printenv GREETING)"
rec prod_configmaps_left "$(k -n prod get cm --no-headers | grep -c '^prod-web-settings-')"

step "4. Deleting"
rec delete_with_changed_source "$(k delete -k "$W/k8s/overlays/dev" 2>&1 >/dev/null | grep -o 'configmaps "dev-web-settings-[a-z0-9]*" not found' | sed 's/-[a-z0-9]\{10\}"/-<new hash>"/' | head -1)"
k delete -k "$W/k8s/overlays/dev" --ignore-not-found >/dev/null 2>&1 || true
rec dev_left_after_delete "$(k -n dev get deploy,svc,cm --no-headers 2>/dev/null | awk '{print $1}' | grep 'dev-web' | sed 's/-[a-z0-9]\{10\}$/-<old hash>/' | paste -sd, || true)"

echo; echo "results in $OUT"
