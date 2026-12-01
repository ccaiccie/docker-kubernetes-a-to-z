#!/usr/bin/env bash
# Lesson 12.05 lab: cluster network policies. Installs the ClusterNetworkPolicy CRD (network-policy-api
# v0.3.1, standard channel, v1beta1), checks what the API accepts and rejects, shows that kind's
# plugin (kindnet) does not enforce it, compares the namespaced NetworkPolicy workaround, and checks
# who may change each kind of policy with RBAC.
# Creates the kind cluster "cnp1" (1 control plane + 1 worker). No ports published.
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
# fetch NS/POD URL -> ok | blocked | refused | dns | other
fetch() { local out; out=$(k -n "${1%%/*}" exec "${1##*/}" -- sh -c "timeout 25 wget -T 3 -q -O- '$2' 2>&1 | head -c 300" 2>&1 || true)
  if echo "$out" | grep -q 'Welcome to nginx'; then echo ok
  elif echo "$out" | grep -qi 'timed out'; then echo blocked
  elif echo "$out" | grep -qi 'refused'; then echo refused
  elif echo "$out" | grep -qi 'bad address'; then echo dns
  else echo "other: $(echo "$out" | tr '\n' ' ' | head -c 60)"; fi; }
settle() { sleep 4; }
matrix() { echo "b->a=$(fetch tenant-b/client http://web.tenant-a) c->a=$(fetch tenant-c/client http://web.tenant-a)"; }
reject() { local out; out=$(k apply -f - 2>&1 >/dev/null || true); echo "$out" | grep -o -E "$1" | head -1 | grep . || echo "accepted"; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name cnp1 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name cnp1 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name cnp1 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
k apply -f "$K8S/app.yaml" >/dev/null
for ns in tenant-a tenant-b tenant-c; do for _ in $(seq 30); do k -n $ns get sa default >/dev/null 2>&1 && break; sleep 1; done; done
k apply -f "$K8S/app.yaml" >/dev/null
k -n tenant-a rollout status deploy/web --timeout=180s >/dev/null
k -n tenant-b wait --for=condition=Ready pod/client --timeout=120s >/dev/null; k -n tenant-c wait --for=condition=Ready pod/client --timeout=120s >/dev/null

step "0. Before any policy"
rec open_matrix "$(matrix)"
rec cnp_api_before "$(k api-resources --api-group=policy.networking.k8s.io --no-headers 2>/dev/null | wc -l)"

step "1. Installing the API"
k apply --server-side -f "$K8S/clusternetworkpolicy-crd-v0.3.1-standard.yaml" >/dev/null
k wait --for=condition=Established crd/clusternetworkpolicies.policy.networking.k8s.io --timeout=60s >/dev/null
rec cnp_namespaced "$(k api-resources --api-group=policy.networking.k8s.io --no-headers | awk '$1=="clusternetworkpolicies"{print $(NF-1)}')"
rec cnp_versions "$(k get crd clusternetworkpolicies.policy.networking.k8s.io -o json | jq -r '[.spec.versions[] | "\(.name)\(if .storage then "*" else "" end)"] | join(",")')"
rec cnp_bundle "$(k get crd clusternetworkpolicies.policy.networking.k8s.io -o jsonpath='{.metadata.annotations.policy\.networking\.k8s\.io/bundle-version} {.metadata.annotations.policy\.networking\.k8s\.io/channel}')"

step "2. What the API accepts"
bad() { cat <<EOF2
apiVersion: policy.networking.k8s.io/v1beta1
kind: ClusterNetworkPolicy
metadata: {name: bad}
spec:
  tier: $1
  priority: $2
  subject: {namespaces: {}}
  ingress: [{action: $3, from: [{namespaces: {}}]}]
EOF2
}
rec reject_priority "$(bad Admin 1001 Deny | reject 'should be less than or equal to 1000')"
rec reject_tier "$(bad Developer 10 Deny | reject 'Unsupported value: "Developer"')"
rec reject_allow "$(bad Admin 10 Allow | reject 'Unsupported value: "Allow"')"
rec accept_accept "$(bad Admin 10 Accept | reject 'error')"
k delete clusternetworkpolicy bad >/dev/null 2>&1 || true

step "3. An Admin-tier Deny on a plugin that doesn't implement it"
k apply -f "$K8S/cnp-deny-b-to-a.yaml" >/dev/null; settle
rec cnp_created "$(k get clusternetworkpolicy isolate-tenant-a-from-b --no-headers | awk '{print $1, $2, $3}')"
rec cnp_matrix "$(matrix)"
rec kindnet_can_read_cnp "$(k auth can-i list clusternetworkpolicies.policy.networking.k8s.io --as=system:serviceaccount:kube-system:kindnet 2>/dev/null || true)"
rec kindnet_can_read_np "$(k auth can-i list networkpolicies.networking.k8s.io --as=system:serviceaccount:kube-system:kindnet 2>/dev/null || true)"
k apply -f "$K8S/cnp-baseline.yaml" -f "$K8S/cnp-pass.yaml" >/dev/null
rec cnp_list "$(k get clusternetworkpolicy --no-headers | awk '{print $1":"$2":"$3}' | sort | paste -sd,)"
rec baseline_matrix "$(matrix)"
k delete clusternetworkpolicy --all >/dev/null; settle

step "4. The namespaced workaround"
k apply -f "$K8S/np-not-tenant-b.yaml" >/dev/null; settle
rec np_matrix "$(matrix)"

step "5. Who can change which policy"
k create rolebinding tenant-a-admins -n tenant-a --clusterrole=admin --user=alice >/dev/null
rec alice_delete_np "$(k auth can-i delete networkpolicies -n tenant-a --as=alice 2>/dev/null || true)"
rec alice_create_cnp "$(k auth can-i create clusternetworkpolicies.policy.networking.k8s.io --as=alice 2>/dev/null || true)"
rec alice_delete_cnp "$(k auth can-i delete clusternetworkpolicies.policy.networking.k8s.io --as=alice 2>/dev/null || true)"
k -n tenant-a delete networkpolicy not-from-tenant-b --as=alice >/dev/null 2>&1 && rec alice_deleted_np yes || rec alice_deleted_np no
settle; rec after_alice_matrix "$(matrix)"

echo; echo "results in $OUT"
