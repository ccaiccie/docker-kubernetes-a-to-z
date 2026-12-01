#!/usr/bin/env bash
# Lesson 20.02 lab: production readiness. The same nginx app deployed naively and production-ready;
# audit.sh scores both against a checklist; Pod Security "restricted" rejects the naive pod; then a
# node drain under traffic shows what replicas, spreading, probes and a PDB buy you.
# Creates the kind cluster "prod1" (1 control plane + 2 workers). No ports published.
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
for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name prod1 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name prod1 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 3 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 3 ] || { echo "only $(k get nodes --no-headers | wc -l) of 3 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name prod1 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
k apply -f "$K8S/naive.yaml" -f "$K8S/ready.yaml" >/dev/null 2>&1 || true
for ns in naive ready; do for _ in $(seq 30); do k -n $ns get sa default >/dev/null 2>&1 && break; sleep 1; done; done
k apply -f "$K8S/naive.yaml" -f "$K8S/ready.yaml" >/dev/null
k -n naive rollout status deploy/web --timeout=120s >/dev/null; k -n ready rollout status deploy/web --timeout=180s >/dev/null
k create ns clients >/dev/null; for _ in $(seq 30); do k -n clients get sa default >/dev/null 2>&1 && break; sleep 1; done
k -n clients run probe --image=alpine:latest --restart=Never --overrides='{"spec":{"nodeSelector":{"kubernetes.io/hostname":"prod1-control-plane"},"tolerations":[{"operator":"Exists"}]}}' --command -- sleep 3600 >/dev/null
k -n clients wait --for=condition=Ready pod/probe --timeout=120s >/dev/null

step "1. The audit"
"$LAB/audit.sh" naive | cat > "$W/audit-naive.txt"; "$LAB/audit.sh" ready | cat > "$W/audit-ready.txt"
rec naive_score "$(tail -1 "$W/audit-naive.txt" | awk '{print $2}')"
rec ready_score "$(tail -1 "$W/audit-ready.txt" | awk '{print $2}')"
rec naive_fails "$(grep -c '^FAIL' "$W/audit-naive.txt")"
rec naive_passes "$(grep '^PASS' "$W/audit-naive.txt" | sed 's/^PASS  //' | paste -sd,)"
rec ready_spread "$(k -n ready get pods -l app=web -o jsonpath='{.items[*].spec.nodeName}' | tr ' ' '\n' | sort -u | wc -l)"
rec ready_runs_as "$(k -n ready exec deploy/web -- id -u)"
rec ready_prestop "$(k -n ready get deploy web -o jsonpath='{.spec.template.spec.containers[0].lifecycle.preStop.sleep.seconds}')"
rec ready_rootfs_readonly "$(k -n ready exec deploy/web -- sh -c 'touch /etc/x 2>&1' | grep -o -i 'read-only file system' | head -1)"

step "2. Pod Security restricted"
rec psa_rejects_naive_pod "$(k -n ready run rootpod --image=nginx:alpine --restart=Never 2>&1 | grep -o 'violates PodSecurity "restricted:latest"' | head -1)"
rec psa_reasons "$(k -n ready run rootpod --image=nginx:alpine --restart=Never 2>&1 | grep -o -E 'allowPrivilegeEscalation != false|unrestricted capabilities|runAsNonRoot != true|seccompProfile' | sort -u | paste -sd,)"

step "3. A node drain under traffic"
probe() { k -n clients exec probe -- sh -c "for i in \$(seq 80); do wget -q -T 1 -O /dev/null http://$1 && echo ok || echo fail; sleep 0.25; done" > "$W/drain-$2.txt" 2>/dev/null; }
probe web.naive.svc.cluster.local naive & P1=$!
probe web.ready.svc.cluster.local ready & P2=$!
sleep 3
k drain prod1-worker --ignore-daemonsets --delete-emptydir-data --timeout=120s >"$W/drain.log" 2>&1 || true
wait $P1 $P2 || true
rec naive_pod_during_drain "$(k -n naive get pods -l app=web -o jsonpath='{.items[*].status.phase}')"
k uncordon prod1-worker >/dev/null
k -n naive rollout status deploy/web --timeout=120s >/dev/null
rec naive_failed_during_drain "$(grep -c '^fail' "$W/drain-naive.txt" || true)"
rec ready_failed_during_drain "$(grep -c '^fail' "$W/drain-ready.txt" || true)"
rec naive_ready_after_uncordon "$(k -n naive get deploy web -o jsonpath='{.status.readyReplicas}')"
rec ready_ready_after_drain "$(k -n ready get deploy web -o jsonpath='{.status.readyReplicas}')"
rec drain_evicted_ready "$(grep -c 'evicting pod ready/' "$W/drain.log" || true)"

echo; echo "results in $OUT"
