#!/usr/bin/env bash
# Lesson 16.03 lab: cluster hardening basics. What the API server exposes to anonymous clients, which
# authorization and admission settings kind starts with, turning on audit logging, and two
# ValidatingAdmissionPolicies: one that denies unpinned image tags, one that only warns and audits.
# Creates the kind cluster "harden" (1 node). The API server is reached only on 127.0.0.1.
# Needs: docker, kind, kubectl, jq, curl on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq curl; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
CP=harden-control-plane
APIPOD=kube-apiserver-$CP
flags() { k -n kube-system get pod $APIPOD -o json | jq -r '.spec.containers[0].command[]'; }
flag() { flags | grep -- "^--$1=" | cut -d= -f2- | head -1 || true; }
# read every API server container's log on the node (kubectl logs shows only the current container)
audit() { dk exec $CP sh -c 'cat /var/log/pods/kube-system_kube-apiserver-*/kube-apiserver/*.log 2>/dev/null' | sed -E 's/^[^ ]+ stdout [FP] //' | grep '^{"kind":"Event"' || true; }
try() { local X; X=$("$@" 2>&1) && echo "accepted: $X" || echo "rejected: $X"; }

for img in "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name harden --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name harden >/dev/null 2>&1; sleep 5
done
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
SERVER=$(k config view --minify -o jsonpath='{.clusters[0].cluster.server}')

step "1. What the API server exposes"
rec api_listens_on "$(echo "$SERVER" | sed -E 's#https://([0-9.]+):[0-9]+#\1#')"
rec anon_version "$(curl -sk "$SERVER/version" | jq -r '.gitVersion')"
rec anon_healthz "$(curl -sk "$SERVER/readyz")"
rec anon_secrets "$(curl -sk "$SERVER/api/v1/namespaces/default/secrets" | jq -r '.code, .message' | paste -sd' ')"
rec authorization_mode "$(flag authorization-mode)"
rec admission_plugins "$(flag enable-admission-plugins)"
X=$(flag anonymous-auth); rec anonymous_auth_flag "${X:-not set (default true)}"
X=$(flag encryption-provider-config); rec secrets_encryption "${X:-not configured}"
rec public_info_viewer "$(k get clusterrolebinding system:public-info-viewer -o jsonpath='{.subjects[*].name}')"

step "2. Turning on audit logging"
dk exec -i $CP sh -c 'cat > /etc/kubernetes/pki/audit-policy.yaml' < "$K8S/audit-policy.yaml"
dk exec $CP sed -i 's#^    - kube-apiserver$#    - kube-apiserver\n    - --audit-policy-file=/etc/kubernetes/pki/audit-policy.yaml\n    - --audit-log-path=-#' /etc/kubernetes/manifests/kube-apiserver.yaml
T0=$(date +%s); sleep 10
for _ in $(seq 120); do k get --raw /readyz >/dev/null 2>&1 && flags 2>/dev/null | grep -q audit-policy-file && break; sleep 2; done
for _ in $(seq 30); do k get --raw /readyz >/dev/null 2>&1 && break; sleep 2; done
rec apiserver_restart_seconds "$(( $(date +%s) - T0 ))"
rec audit_flags "$(flags | grep -c -- '--audit-')"
k apply -f "$K8S/namespaces.yaml" >/dev/null
for _ in $(seq 30); do k -n audit-demo get sa default >/dev/null 2>&1 && break; sleep 1; done
k -n audit-demo create secret generic db --from-literal=password=lab-audit-secret-4711 >/dev/null
k -n audit-demo get secret db -o json >/dev/null
k -n audit-demo get secret db --as=mallory >/dev/null 2>&1 || true
k -n audit-demo create configmap settings --from-literal=mode=lab-audit-config-0815 >/dev/null
sleep 3; audit > "$W/audit.jsonl"
rec audit_events "$( [ "$(wc -l < "$W/audit.jsonl")" -gt 0 ] && echo present || echo none)"
rec secret_get_by_admin "$(jq -r 'select(.objectRef.resource=="secrets" and .objectRef.name=="db" and .verb=="get" and .user.username=="kubernetes-admin" and (.impersonatedUser==null)) | .level + " " + (.responseStatus.code|tostring)' "$W/audit.jsonl" | head -1)"
rec secret_value_in_audit "$(grep -c 'lab-audit-secret-4711' "$W/audit.jsonl" || true)"
rec impersonated_get "$(jq -r 'select(.objectRef.resource=="secrets" and .impersonatedUser.username=="mallory") | .user.username + " as " + .impersonatedUser.username + " " + (.responseStatus.code|tostring)' "$W/audit.jsonl" | head -1)"
rec configmap_level "$(jq -r 'select(.objectRef.resource=="configmaps" and .objectRef.name=="settings" and .verb=="create") | .level' "$W/audit.jsonl" | head -1)"
rec configmap_value_in_audit "$( [ "$(grep -c 'lab-audit-config-0815' "$W/audit.jsonl")" -gt 0 ] && echo yes || echo no)"
rec pods_not_audited "$(jq -r 'select(.objectRef.resource=="pods")' "$W/audit.jsonl" | wc -l)"

step "3. A ValidatingAdmissionPolicy that denies"
k apply -f "$K8S/policy-pinned-tags.yaml" >/dev/null
T0=$(date +%s); for _ in $(seq 60); do k -n audit-demo run probe --image=alpine:latest --dry-run=server >/dev/null 2>&1 || break; sleep 1; done
rec policy_active_seconds "$(( $(date +%s) - T0 ))"
R=$(try k -n audit-demo run web --image=alpine:latest --dry-run=server)
rec latest_in_enforced "$(echo "$R" | grep -o '^rejected')"
rec latest_message "$(echo "$R" | grep -o 'ValidatingAdmissionPolicy .pinned-image-tags. with binding .pinned-image-tags. denied request: every container image must have a pinned tag (not :latest)' | head -1)"
rec untagged_in_enforced "$(try k -n audit-demo run web --image=alpine --dry-run=server | grep -o '^rejected\|^accepted')"
rec pinned_in_enforced "$(try k -n audit-demo run web --image=alpine:3.22 --dry-run=server | grep -o '^rejected\|^accepted')"
rec latest_in_sandbox "$(try k -n sandbox run web --image=alpine:latest --dry-run=server | grep -o '^rejected\|^accepted')"

step "4. A policy that warns and audits"
k apply -f "$K8S/policy-team-label.yaml" >/dev/null
for _ in $(seq 60); do k -n audit-demo create deployment probe --image=alpine:3.22 --dry-run=server 2>&1 | grep -q 'Warning' && break; sleep 1; done
R=$(k -n audit-demo create deployment nolabel --image=alpine:3.22 --replicas=0 2>&1)
rec warn_message "$(echo "$R" | grep -o 'Warning: Validation failed for ValidatingAdmissionPolicy .team-label. with binding .team-label.: Deployments should carry a team label' | head -1)"
rec warn_created "$(echo "$R" | grep -o 'deployment.apps/nolabel created')"
sleep 3; audit > "$W/audit2.jsonl"
rec audit_annotation "$(jq -r 'select(.objectRef.resource=="deployments" and .objectRef.name=="nolabel" and .verb=="create") | .annotations["validation.policy.admission.k8s.io/validation_failure"] // empty' "$W/audit2.jsonl" | head -1 | jq -r '.[0].message // empty' 2>/dev/null)"
R=$(k -n audit-demo apply --dry-run=server -f - 2>&1 <<'EOF'
apiVersion: apps/v1
kind: Deployment
metadata: {name: labelled, labels: {team: payments}}
spec:
  selector: {matchLabels: {app: labelled}}
  template:
    metadata: {labels: {app: labelled}}
    spec:
      containers: [{name: app, image: "alpine:3.22"}]
EOF
)
rec labelled_warning "$(echo "$R" | grep -c 'Warning' || true)"

echo; echo "results in $OUT"
