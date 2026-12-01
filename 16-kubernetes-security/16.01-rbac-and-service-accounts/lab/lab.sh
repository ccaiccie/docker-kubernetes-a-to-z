#!/usr/bin/env bash
# Lesson 16.01 lab: authentication vs authorization. Who the kind admin is, a new user "jane" with a
# client certificate issued through the CertificateSigningRequest API, Roles and RoleBindings,
# a group binding to the built-in "edit" ClusterRole, a ClusterRoleBinding, RBAC's escalation
# check, and ServiceAccount tokens used from inside a pod.
# Creates the kind cluster "rbac" (1 node). No ports published. Never touches ~/.kube/config.
# Needs: docker, kind, kubectl, jq, openssl on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq openssl; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
jane() { kubectl --kubeconfig "$W/jane.kubeconfig" "$@"; }
can() { jane auth can-i "$@" 2>/dev/null || true; }
err() { local X; X=$("$@" 2>&1) && echo "allowed" || echo "$X"; }
b64url() { local p=$1; p=${p//-/+}; p=${p//_//}; while [ $(( ${#p} % 4 )) -ne 0 ]; do p="$p="; done; echo "$p" | base64 -d; }

for img in alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name rbac --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name rbac >/dev/null 2>&1; sleep 5
done
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image alpine:latest --name rbac >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
k apply -f "$K8S/namespace.yaml" >/dev/null
for _ in $(seq 30); do k -n dev get sa default >/dev/null 2>&1 && break; sleep 1; done

step "1. Who is the kind admin?"
rec admin_whoami "$(k auth whoami -o json | jq -r '.status.userInfo | .username + " groups=" + (.groups | join(","))')"
k config view --raw --minify -o jsonpath='{.users[0].user.client-certificate-data}' | base64 -d > "$W/admin.crt"
rec admin_cert_subject "$(openssl x509 -in "$W/admin.crt" -noout -subject -nameopt RFC2253 | sed 's/^subject=//')"
rec admin_cert_issuer "$(openssl x509 -in "$W/admin.crt" -noout -issuer -nameopt RFC2253 | sed 's/^issuer=//')"
rec builtin_clusterroles "$(for r in cluster-admin admin edit view; do k get clusterrole $r >/dev/null 2>&1 && echo $r; done | paste -sd,)"

step "2. A new user: jane, through the CertificateSigningRequest API"
openssl genrsa -out "$W/jane.key" 2048 2>/dev/null
openssl req -new -key "$W/jane.key" -subj "/CN=jane/O=dev-team" -out "$W/jane.csr" 2>/dev/null
cat <<EOF | k apply -f - >/dev/null
apiVersion: certificates.k8s.io/v1
kind: CertificateSigningRequest
metadata: {name: jane}
spec:
  request: $(base64 -w0 < "$W/jane.csr")
  signerName: kubernetes.io/kube-apiserver-client
  expirationSeconds: 86400
  usages: [client auth]
EOF
X=$(k get csr jane -o jsonpath='{.status.conditions[*].type}'); rec csr_before_approval "${X:-Pending}"
k certificate approve jane >/dev/null
for _ in $(seq 30); do [ -n "$(k get csr jane -o jsonpath='{.status.certificate}')" ] && break; sleep 1; done
rec csr_after_approval "$(k get csr jane -o jsonpath='{.status.conditions[*].type}')"
k get csr jane -o jsonpath='{.status.certificate}' | base64 -d > "$W/jane.crt"
rec jane_cert_subject "$(openssl x509 -in "$W/jane.crt" -noout -subject -nameopt RFC2253 | sed 's/^subject=//')"
rec jane_cert_days "$(( ( $(date -d "$(openssl x509 -in "$W/jane.crt" -noout -enddate | cut -d= -f2)" +%s) - $(date +%s) + 3600 ) / 86400 ))"
SERVER=$(k config view --minify -o jsonpath='{.clusters[0].cluster.server}')
k config view --raw --minify -o jsonpath='{.clusters[0].cluster.certificate-authority-data}' | base64 -d > "$W/ca.crt"
J=$W/jane.kubeconfig
kubectl --kubeconfig "$J" config set-cluster rbac --server="$SERVER" --certificate-authority="$W/ca.crt" --embed-certs=true >/dev/null
kubectl --kubeconfig "$J" config set-credentials jane --client-certificate="$W/jane.crt" --client-key="$W/jane.key" --embed-certs=true >/dev/null
kubectl --kubeconfig "$J" config set-context jane --cluster=rbac --user=jane --namespace=dev >/dev/null
kubectl --kubeconfig "$J" config use-context jane >/dev/null
rec jane_whoami "$(jane auth whoami -o json | jq -r '.status.userInfo | .username + " groups=" + (.groups | join(","))')"

step "3. Authenticated is not authorized"
rec jane_list_pods_no_rbac "$(err jane get pods -n dev | grep -o 'User "jane" cannot list resource "pods" in API group "" in the namespace "dev"' | head -1)"
rec jane_can_list_pods_no_rbac "$(can list pods -n dev)"

step "4. A Role and a RoleBinding"
k apply -f "$K8S/pod-reader.yaml" >/dev/null
rec jane_list_pods_dev "$(err jane get pods -n dev | sed 's/No resources found in dev namespace./allowed/' | head -1)"
rec jane_can_list_pods_default "$(can list pods -n default)"
rec jane_can_delete_pods_dev "$(can delete pods -n dev)"
rec jane_can_get_secrets_dev "$(can get secrets -n dev)"

step "5. A group bound to the built-in edit ClusterRole, in one namespace"
k apply -f "$K8S/team-edit.yaml" >/dev/null
rec jane_create_deploy_dev "$(err jane create deployment web --image=alpine:latest -n dev -- sleep 3600 | grep -o 'allowed\|created' | head -1)"
rec jane_can_create_deploy_default "$(can create deployments -n default)"
rec edit_can_get_secrets "$(can get secrets -n dev)"
rec edit_can_create_rolebindings "$(can create rolebindings -n dev)"
rec edit_can_create_roles "$(can create roles -n dev)"

step "6. Cluster-scoped resources need a ClusterRoleBinding"
rec jane_nodes_before "$(err jane get nodes | grep -o 'cannot list resource "nodes" in API group "" at the cluster scope' | head -1)"
k apply -f "$K8S/node-viewer.yaml" >/dev/null
rec jane_nodes_after "$(jane get nodes --no-headers | wc -l) node(s)"

step "7. RBAC blocks privilege escalation"
k apply -f "$K8S/binder.yaml" >/dev/null
rec jane_binds_pod_reader_to_bob "$(err jane create rolebinding bob-reads-pods --role=pod-reader --user=bob -n dev | grep -o 'allowed\|created' | head -1)"
rec jane_binds_admin_to_herself "$(err jane apply -f "$K8S/escalate.yaml" | grep -o 'is attempting to grant RBAC permissions not currently held' | head -1)"

step "8. ServiceAccounts and their tokens"
k apply -f "$K8S/sa-pods.yaml" >/dev/null; k -n dev wait --for=condition=Ready pod/app pod/no-token --timeout=120s >/dev/null
SAD=/var/run/secrets/kubernetes.io/serviceaccount
rec token_files "$(k -n dev exec app -- ls $SAD | paste -sd,)"
rec no_token_pod "$(k -n dev exec no-token -- sh -c "ls $SAD 2>/dev/null | wc -l") files"
rec default_sa_pod "$(k -n dev get pod no-token -o jsonpath='{.spec.serviceAccountName}')"
TOK=$(k -n dev exec app -- cat $SAD/token)
C=$(b64url "$(echo "$TOK" | cut -d. -f2)")
rec token_subject "$(echo "$C" | jq -r '.sub')"
rec token_audience "$(echo "$C" | jq -r '.aud | join(",")')"
rec token_lifetime_seconds "$(echo "$C" | jq '.exp - .iat')"
rec token_warnafter_seconds "$(echo "$C" | jq '.["kubernetes.io"].warnafter - .iat')"
rec token_bound_to_pod "$(echo "$C" | jq -r '.["kubernetes.io"].pod.name')"
rec secrets_in_dev "$(k -n dev get secrets --no-headers 2>/dev/null | wc -l)"
CALL='T=$(cat /var/run/secrets/kubernetes.io/serviceaccount/token); wget -q -O- --no-check-certificate --header "Authorization: Bearer $T" https://kubernetes.default.svc/api/v1/namespaces/dev/pods 2>&1 | head -c 300'
rec in_pod_call_before "$(k -n dev exec app -- sh -c "$CALL" | grep -o '403 Forbidden' | head -1)"
k apply -f "$K8S/sa-binding.yaml" >/dev/null; sleep 2
rec in_pod_call_after "$(k -n dev exec app -- sh -c "$CALL" | tr -d ' \n' | grep -o '"kind":"PodList"' | head -1)"
rec sa_can_delete_pods "$(k auth can-i delete pods -n dev --as=system:serviceaccount:dev:app)"
rec admin_impersonates_jane "$(k auth can-i list pods -n dev --as=jane)"

echo; echo "results in $OUT"
