#!/usr/bin/env bash
# Lesson 13.02 lab: Secrets. Types and their validation, base64 vs encryption, what etcd stores,
# turning on encryption at rest, env vs files (tmpfs), and why "can create pods" or "can list
# secrets" means "can read secrets". Creates the kind cluster "sec" (1 node). No ports published.
# Every credential in this lab is a dummy value; the encryption key is random and lives only
# inside the cluster, which cleanup deletes.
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
CP=sec-control-plane
# raw bytes etcd holds for a Secret
etcd_raw() { k -n kube-system exec "etcd-$CP" -- etcdctl --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt --cert=/etc/kubernetes/pki/etcd/server.crt --key=/etc/kubernetes/pki/etcd/server.key \
  get "/registry/secrets/default/$1" --print-value-only; }
etcd_has_plaintext() { etcd_raw "$1" | grep -a -c "$2" || true; }
etcd_prefix() { etcd_raw "$1" | head -c 40 | tr -c '[:print:]' '.' | grep -o '^k8s:enc:[a-z0-9]*:v1:[a-z0-9]*' || echo "k8s (unencrypted protobuf)"; }

for img in alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name sec --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name sec >/dev/null 2>&1; sleep 5
done
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
[ "$(k get nodes --no-headers | wc -l)" = 1 ] || { echo "the node didn't join: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
for _ in 1 2 3; do kd load docker-image alpine:latest --name sec >>"$W/kind-load.log" 2>&1 && break; sleep 2; done

step "1. Types and validation"
k apply -f "$K8S/secrets.yaml" >/dev/null
k create secret generic api-token --from-literal=token=dummy-token-0000 >/dev/null
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$W/tls.key" -out "$W/tls.crt" -subj "/CN=demo.example.test" -days 1 >/dev/null 2>&1
k create secret tls demo-tls --cert="$W/tls.crt" --key="$W/tls.key" >/dev/null
k create secret docker-registry regcred --docker-server=registry.example.test --docker-username=demo --docker-password=not-a-real-password >/dev/null
for s in db-creds basic api-token demo-tls regcred; do
  rec "type_$s" "$(k get secret $s -o jsonpath='{.type}') keys=$(k get secret $s -o json | jq -r '.data | keys | join(",")')"
done
rec bad_tls "$(k apply -f "$K8S/bad-tls.yaml" 2>&1 | grep -o 'data\[tls.key\]: Required value' | head -1)"
rec stringdata_stored_as "$(k get secret db-creds -o json | jq -r 'if .stringData then "stringData" else "data (base64)" end')"

step "2. base64 is an encoding, not encryption"
rec data_password_field "$(k get secret db-creds -o jsonpath='{.data.password}')"
rec decoded "$(k get secret db-creds -o jsonpath='{.data.password}' | base64 -d)"
rec describe_shows_value "$(k describe secret db-creds | grep -c 'not-a-real-password-1234' || true)"
rec describe_shows_size "$(k describe secret db-creds | grep -o 'password:  *[0-9]* bytes' | tr -s ' ')"

step "3. What etcd stores, before encryption at rest"
rec etcd_prefix_before "$(etcd_prefix db-creds)"
rec etcd_plaintext_before "$(etcd_has_plaintext db-creds not-a-real-password-1234)"

step "4. Turning on encryption at rest"
KEY=$(head -c 32 /dev/urandom | base64)
cat > "$W/enc.yaml" <<ENC
apiVersion: apiserver.config.k8s.io/v1
kind: EncryptionConfiguration
resources:
  - resources: [secrets]
    providers:
      - secretbox:
          keys:
            - name: key1
              secret: $KEY
      - identity: {}
ENC
dk exec -i $CP sh -c 'cat > /etc/kubernetes/pki/enc.yaml && chmod 600 /etc/kubernetes/pki/enc.yaml' < "$W/enc.yaml"
rm -f "$W/enc.yaml"
dk exec $CP sed -i 's#^    - kube-apiserver$#    - kube-apiserver\n    - --encryption-provider-config=/etc/kubernetes/pki/enc.yaml#' /etc/kubernetes/manifests/kube-apiserver.yaml
T0=$(date +%s); sleep 10
for _ in $(seq 120); do k get --raw /readyz >/dev/null 2>&1 && k -n kube-system get pod kube-apiserver-$CP -o yaml 2>/dev/null | grep -q encryption-provider-config && break; sleep 2; done
for _ in $(seq 30); do k get --raw /readyz >/dev/null 2>&1 && break; sleep 2; done
rec apiserver_restart_seconds "$(( $(date +%s) - T0 ))"
rec apiserver_has_flag "$(k -n kube-system get pod kube-apiserver-$CP -o yaml | grep -c 'encryption-provider-config=/etc/kubernetes/pki/enc.yaml')"
k create secret generic after-enc --from-literal=password=created-after-encryption-5678 >/dev/null
rec etcd_prefix_new_secret "$(etcd_prefix after-enc)"
rec etcd_plaintext_new_secret "$(etcd_has_plaintext after-enc created-after-encryption-5678)"
rec etcd_plaintext_old_secret_still "$(etcd_has_plaintext db-creds not-a-real-password-1234)"
k get secrets -o json | k replace -f - >/dev/null
rec etcd_prefix_old_after_rewrite "$(etcd_prefix db-creds)"
rec etcd_plaintext_old_after_rewrite "$(etcd_has_plaintext db-creds not-a-real-password-1234)"
rec api_still_returns_value "$(k get secret db-creds -o jsonpath='{.data.password}' | base64 -d)"

step "5. Using a Secret in a pod"
k apply -f "$K8S/consumer.yaml" >/dev/null; k wait --for=condition=Ready pod/consumer --timeout=120s >/dev/null
rec env_value "$(k exec consumer -c sh -- printenv DB_PASSWORD)"
rec file_value "$(k exec consumer -c sh -- cat /etc/creds/password)"
rec volume_fs_type "$(k exec consumer -c sh -- awk '$2=="/etc/creds" {print $3}' /proc/mounts)"
rec file_mode "$(k exec consumer -c sh -- stat -L -c '%a' /etc/creds/password)"
rec other_container_sees_secret "$(k exec consumer -c other -- sh -c 'ls /etc/creds 2>/dev/null | wc -l; printenv DB_PASSWORD | wc -l' | paste -sd/)"
rec describe_pod_shows_value "$(k describe pod consumer | grep -c 'not-a-real-password-1234' || true)"
rec describe_pod_shows_reference "$(k describe pod consumer | grep -o "<set to the key 'password' in secret 'db-creds'>" | head -1)"
rec pod_spec_contains_value "$(k get pod consumer -o yaml | grep -c 'not-a-real-password-1234' || true)"

step "6. Who can read a Secret?"
k apply -f "$K8S/rbac.yaml" >/dev/null
DEV=system:serviceaccount:default:dev; LISTER=system:serviceaccount:default:lister
rec dev_can_get_secrets "$(k auth can-i get secrets --as=$DEV)"
rec dev_can_create_pods "$(k auth can-i create pods --as=$DEV)"
rec dev_get_secret_directly "$(k get secret db-creds --as=$DEV 2>&1 | grep -o 'Forbidden' | head -1)"
k apply -f "$K8S/sneaky.yaml" --as=$DEV >/dev/null
for _ in $(seq 60); do [ "$(k get pod sneaky -o jsonpath='{.status.phase}')" = Succeeded ] && break; sleep 1; done
rec dev_reads_secret_via_pod "$(k logs sneaky --as=$DEV)"
rec lister_can_get "$(k auth can-i get secrets --as=$LISTER)"
rec lister_can_list "$(k auth can-i list secrets --as=$LISTER)"
rec lister_get_one "$(k get secret db-creds --as=$LISTER 2>&1 | grep -o 'Forbidden' | head -1)"
rec lister_list_reveals_value "$(k get secrets -o json --as=$LISTER | jq -r '.items[] | select(.metadata.name=="db-creds") | .data.password' | base64 -d)"

echo; echo "results in $OUT"
