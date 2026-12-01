#!/usr/bin/env bash
# Lesson 16.02 lab: pod security. securityContext settings measured from inside containers (user and
# groups, runAsNonRoot, a read-only root filesystem, capabilities, no_new_privs, seccomp, privileged),
# then Pod Security Admission: baseline and restricted namespaces, warn mode, a dry-run label check,
# and a Deployment whose pods are refused.
# Creates the kind cluster "psa" (1 node). No ports published.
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
x() { k exec "$1" -- sh -c "$2"; }
status() { x "$1" "grep '^$2:' /proc/1/status | awk '{print \$2}'"; }
try() { local X; X=$("$@" 2>&1) && echo "accepted: $X" || echo "rejected: $X"; }

for img in alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name psa --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name psa >/dev/null 2>&1; sleep 5
done
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image alpine:latest --name psa >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
for _ in $(seq 30); do k get sa default >/dev/null 2>&1 && break; sleep 1; done

step "1. The defaults"
k apply -f "$K8S/security-context.yaml" >/dev/null
k wait --for=condition=Ready pod/plain pod/as-user pod/readonly pod/hardened pod/privileged --timeout=180s >/dev/null
rec plain_id "$(x plain id)"
rec plain_capeff "$(status plain CapEff)"
rec plain_nonewprivs "$(status plain NoNewPrivs)"
rec plain_seccomp "$(status plain Seccomp)"
rec plain_write_root "$(x plain 'touch /probe && echo writable || echo read-only')"

step "2. Users and groups"
rec as_user_id "$(x as-user id)"
x as-user 'touch /data/f'
rec as_user_file "$(x as-user "stat -c '%u:%g' /data/f")"
rec as_user_dir_group "$(x as-user "stat -c '%g' /data")"
E=""; for _ in $(seq 60); do E=$(k get pod nonroot-only -o jsonpath='{.status.containerStatuses[0].state.waiting.message}'); [ -n "$E" ] && break; sleep 1; done
rec nonroot_only_reason "$(k get pod nonroot-only -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}')"
rec nonroot_only_message "$(echo "$E" | grep -o 'container has runAsNonRoot and image will run as root' | head -1)"

step "3. A read-only root filesystem"
rec readonly_root "$(x readonly 'touch /probe 2>&1 || true' | grep -o 'Read-only file system' | head -1)"
rec readonly_tmp "$(x readonly 'touch /tmp/ok && echo writable')"

step "4. Capabilities, no_new_privs and seccomp"
rec hardened_capeff "$(status hardened CapEff)"
rec hardened_nonewprivs "$(status hardened NoNewPrivs)"
rec hardened_seccomp "$(status hardened Seccomp)"
rec hardened_chown "$(x hardened 'touch /tmp/c; chown 1:1 /tmp/c 2>&1 || true' | grep -o 'Operation not permitted' | head -1)"
rec plain_chown "$(x plain 'touch /tmp/c; chown 1:1 /tmp/c && echo allowed')"

step "5. privileged: true"
rec privileged_capeff "$(status privileged CapEff)"
rec privileged_dev_count_vs_plain "$( [ "$(x privileged 'ls /dev | wc -l')" -gt "$(x plain 'ls /dev | wc -l')" ] && echo more || echo same)"
rec privileged_sees_node_disk "$(x privileged 'ls /dev' | grep -cE '^(sd|vd|nvme|dm-|loop)' | awk '{print ($1>0)?"yes":"no"}')"
k delete -f "$K8S/security-context.yaml" --wait=false >/dev/null

step "6. Pod Security Admission: baseline"
k create namespace base >/dev/null; k label namespace base pod-security.kubernetes.io/enforce=baseline >/dev/null
for _ in $(seq 30); do k -n base get sa default >/dev/null 2>&1 && break; sleep 1; done
R=$(try k -n base apply -f "$K8S/psa-privileged.yaml"); echo "$R" | cat > "$W/base-privileged.txt"
rec base_privileged "$(echo "$R" | grep -o '^rejected')"
rec base_privileged_msg "$(echo "$R" | grep -o 'violates PodSecurity "baseline:latest": privileged (container "app" must not set securityContext.privileged=true)' | head -1)"
R=$(try k -n base apply -f "$K8S/psa-hostpath.yaml")
rec base_hostpath "$(echo "$R" | grep -o 'hostPath volumes (volume "h")' | head -1)"
rec base_plain "$(try k -n base apply -f "$K8S/psa-plain.yaml" | cut -d: -f1)"

step "7. Pod Security Admission: restricted"
k create namespace strict >/dev/null; k label namespace strict pod-security.kubernetes.io/enforce=restricted >/dev/null
for _ in $(seq 30); do k -n strict get sa default >/dev/null 2>&1 && break; sleep 1; done
R=$(try k -n strict apply -f "$K8S/psa-plain.yaml"); echo "$R" | cat > "$W/strict-plain.txt"
rec strict_plain "$(echo "$R" | grep -o '^rejected')"
for v in 'allowPrivilegeEscalation != false' 'unrestricted capabilities' 'runAsNonRoot != true' 'seccompProfile'; do
  rec "strict_lists_$(echo "$v" | tr -cd 'a-zA-Z')" "$(echo "$R" | grep -c -F "$v")"
done
R=$(try k -n strict apply -f "$K8S/psa-restricted-ok.yaml"); rec strict_compliant "$(echo "$R" | cut -d: -f1)"
k -n strict wait --for=condition=Ready pod/compliant --timeout=120s >/dev/null
rec compliant_id "$(k -n strict exec compliant -- id)"
k -n strict apply -f "$K8S/psa-deploy.yaml" >/dev/null 2>&1 || true
sleep 8; RS=$(k -n strict get rs -l app=legacy -o jsonpath='{.items[0].metadata.name}')
E=""; for _ in $(seq 60); do E=$(k -n strict get events --field-selector involvedObject.name="$RS",reason=FailedCreate -o jsonpath='{.items[*].message}'); [ -n "$E" ] && break; sleep 1; done
rec deploy_created "$(k -n strict get deploy legacy -o jsonpath='{.metadata.name}')"
rec deploy_pods "$(k -n strict get pods -l app=legacy --no-headers 2>/dev/null | wc -l)"
rec deploy_event "$(echo "$E" | grep -o 'violates PodSecurity "restricted:latest"' | head -1)"

step "8. warn mode and a dry run"
k create namespace trial >/dev/null; k label namespace trial pod-security.kubernetes.io/enforce=baseline pod-security.kubernetes.io/warn=restricted >/dev/null
for _ in $(seq 30); do k -n trial get sa default >/dev/null 2>&1 && break; sleep 1; done
R=$(k -n trial apply -f "$K8S/psa-plain.yaml" 2>&1)
rec trial_warning "$(echo "$R" | grep -o 'Warning: would violate PodSecurity "restricted:latest"' | head -1)"
rec trial_created "$(echo "$R" | grep -o 'pod/root-pod created' | head -1)"
R=$(k label --dry-run=server --overwrite namespace trial pod-security.kubernetes.io/enforce=restricted 2>&1)
rec dry_run_warning "$(echo "$R" | grep -o 'existing pods in namespace "trial" violate the new PodSecurity enforce level "restricted:latest"' | head -1)"
rec dry_run_names_pod "$(echo "$R" | grep -c 'root-pod')"
rec trial_label_unchanged "$(k get namespace trial -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}')"
rec default_ns_labels "$(k get namespace default -o json | jq -r '[.metadata.labels | keys[] | select(startswith("pod-security"))] | length')"

echo; echo "results in $OUT"
