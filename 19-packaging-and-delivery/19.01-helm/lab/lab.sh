#!/usr/bin/env bash
# Lesson 19.01 lab: Helm 4 with a small local chart (chart/web). Lint and template, install, the
# release Secret, server-side apply, upgrade with a values file (and the checksum trick that rolls
# pods on config changes), history, a failing upgrade with --rollback-on-failure, rollback, and
# uninstall.
# Creates the kind cluster "hm1" (1 control plane + 1 worker). No ports published.
# Needs: docker, kind, kubectl, jq, helm (v4) on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq helm; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
CH="$LAB/chart/web"; VP="$LAB/values-prod.yaml"
for img in nginx:alpine "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"

step "1. Lint and template, no cluster needed"
rec helm_version "$(helm version --template '{{.Version}}')"
rec lint "$(helm lint "$CH" 2>&1 | tail -1)"
rec template_kinds "$(helm template demo "$CH" | grep '^kind:' | awk '{print $2}' | sort | paste -sd,)"
rec template_set_replicas "$(helm template demo "$CH" --set replicaCount=2 | grep 'replicas:' | awk '{print $2}')"
rec template_prod_greeting "$(helm template demo "$CH" -f "$VP" | grep 'GREETING:' | sed 's/.*GREETING: *//')"

step "2. Install"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name hm1 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name hm1 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine --name hm1 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
for _ in $(seq 30); do k get sa default >/dev/null 2>&1 && break; sleep 1; done
helm install demo "$CH" -n app --create-namespace --wait --timeout 180s >"$W/install.txt" 2>&1
rec install_status "$(helm status demo -n app -o json | jq -r '"\(.info.status) revision=\(.version)"')"
rec install_notes "$(helm status demo -n app -o json | jq -r '.info.notes' | head -1)"
rec ready_after_install "$(k -n app get deploy demo-web -o jsonpath='{.status.readyReplicas}')"
rec release_secret "$(k -n app get secret -l owner=helm -o jsonpath='{range .items[*]}{.metadata.name}:{.type}{"\n"}{end}')"
rec field_managers "$(k -n app get deploy demo-web -o json --show-managed-fields | jq -r '[.metadata.managedFields[] | "\(.manager):\(.operation)"] | unique | join(",")')"

step "3. Upgrade with a values file"
CS1=$(k -n app get deploy demo-web -o jsonpath='{.spec.template.metadata.annotations.checksum/config}')
helm upgrade demo "$CH" -n app -f "$VP" --wait --timeout 180s >/dev/null 2>&1
rec upgrade_status "$(helm status demo -n app -o json | jq -r '"\(.info.status) revision=\(.version)"')"
rec ready_after_upgrade "$(k -n app get deploy demo-web -o jsonpath='{.status.readyReplicas}')"
rec greeting_in_pod "$(k -n app exec deploy/demo-web -- printenv GREETING)"
CS2=$(k -n app get deploy demo-web -o jsonpath='{.spec.template.metadata.annotations.checksum/config}')
rec checksum_changed "$( [ "$CS1" != "$CS2" ] && echo yes || echo no)"
rec user_values "$(helm get values demo -n app -o json | jq -c '{replicaCount, greeting}')"

step "4. A failing upgrade"
T0=$(date +%s)
if helm upgrade demo "$CH" -n app -f "$VP" --set image.tag=does-not-exist --wait --timeout 45s --rollback-on-failure >"$W/fail.txt" 2>&1; then rec failed_upgrade_exit 0; else rec failed_upgrade_exit nonzero; fi
rec failed_upgrade_seconds_ok "$( [ $(( $(date +%s) - T0 )) -ge 40 ] && echo yes || echo no)"
rec history "$(helm history demo -n app -o json | jq -r '[.[] | "\(.revision):\(.status)"] | join(",")')"
k -n app rollout status deploy/demo-web --timeout=120s >/dev/null
rec image_after_rollback "$(k -n app get deploy demo-web -o jsonpath='{.spec.template.spec.containers[0].image}')"
rec ready_after_failed "$(k -n app get deploy demo-web -o jsonpath='{.status.readyReplicas}')"

step "5. Rollback to revision 1"
helm rollback demo 1 -n app --wait --timeout 120s >/dev/null 2>&1
rec rollback_status "$(helm status demo -n app -o json | jq -r '"\(.info.status) revision=\(.version)"')"
k -n app rollout status deploy/demo-web --timeout=120s >/dev/null
rec replicas_after_rollback "$(k -n app get deploy demo-web -o jsonpath='{.spec.replicas}')"
rec greeting_after_rollback "$(k -n app exec deploy/demo-web -- printenv GREETING)"
rec release_secrets "$(k -n app get secret -l owner=helm --no-headers | wc -l)"

step "6. Uninstall"
helm uninstall demo -n app --wait >/dev/null 2>&1
rec after_uninstall_objects "$(k -n app get deploy,svc,cm --no-headers 2>/dev/null | grep -c demo-web || true)"
rec after_uninstall_secrets "$(k -n app get secret -l owner=helm --no-headers 2>/dev/null | wc -l)"
rec namespace_left "$(k get ns app -o jsonpath='{.status.phase}')"

echo; echo "results in $OUT"
