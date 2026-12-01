#!/usr/bin/env bash
# Lesson 17.03 lab: disruptions and availability. A PodDisruptionBudget guarding node drains, and two
# rolling updates of a slow-starting app measured under live traffic: one naive, one careful
# (readiness probe, maxUnavailable 0, preStop pause).
# Creates the kind cluster "avail" (1 control plane + 3 workers). No ports published.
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
pdb() { k get pdb web -o jsonpath="{.status.$1}"; }
web_on() { k get pods -l app=web --field-selector=status.phase=Running -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | sort; }
traffic() { # service seconds -> writes OK/FAIL lines to work/<service>.log
  (k exec client -- sh -c "end=\$((\$(date +%s)+$2)); while [ \$(date +%s) -lt \$end ]; do if wget -q -T 1 -O /dev/null http://$1; then echo OK; else echo FAIL; fi; sleep 0.1; done" 2>/dev/null | cat > "$W/$1.log") &
}

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name avail --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name avail >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 4 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 4 ] || { echo "only $(k get nodes --no-headers | wc -l) of 4 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name avail >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
for _ in $(seq 30); do k get sa default >/dev/null 2>&1 && break; sleep 1; done

step "1. A PodDisruptionBudget and node drains"
k apply -f "$K8S/web.yaml" >/dev/null; k rollout status deploy/web --timeout=180s >/dev/null
for _ in $(seq 30); do [ "$(pdb disruptionsAllowed)" = 1 ] && break; sleep 1; done
rec web_nodes "$(web_on | uniq | wc -l) nodes"
rec pdb_initial "healthy=$(pdb currentHealthy) desired=$(pdb desiredHealthy) allowed=$(pdb disruptionsAllowed)"
N1=$(web_on | sed -n 1p); N2=$(web_on | sed -n 2p)
k drain "$N1" --ignore-daemonsets --delete-emptydir-data --timeout=60s 2>&1 | cat > "$W/drain1.log"
rec drain1 "$(grep -o 'drained' "$W/drain1.log" | head -1)"
for _ in $(seq 30); do [ "$(pdb disruptionsAllowed)" = 0 ] && break; sleep 1; done
rec replacement "$(k get pods -l app=web --field-selector=status.phase=Pending --no-headers | wc -l) pending"
rec pdb_after_drain1 "healthy=$(pdb currentHealthy) allowed=$(pdb disruptionsAllowed)"
set +e; k drain "$N2" --ignore-daemonsets --delete-emptydir-data --timeout=20s 2>&1 | cat > "$W/drain2.log"; D2=${PIPESTATUS[0]}; set -e
rec drain2_blocked "$( [ "$D2" -ne 0 ] && echo yes || echo no)"
rec drain2_reason "$(grep -o "Cannot evict pod as it would violate the pod's disruption budget" "$W/drain2.log" | head -1)"
rec web_running_during "$(web_on | wc -l)"
k uncordon "$N1" >/dev/null
for _ in $(seq 60); do [ "$(pdb disruptionsAllowed)" = 1 ] && break; sleep 1; done
rec pdb_after_uncordon "healthy=$(pdb currentHealthy) allowed=$(pdb disruptionsAllowed)"
k drain "$N2" --ignore-daemonsets --delete-emptydir-data --timeout=60s 2>&1 | cat > "$W/drain3.log"
rec drain2_retry "$(grep -o 'drained' "$W/drain3.log" | head -1)"
k uncordon "$N2" >/dev/null; k rollout status deploy/web --timeout=120s >/dev/null
k delete -f "$K8S/web.yaml" --wait=true >/dev/null

step "2. A naive rolling update under traffic"
k apply -f "$K8S/client.yaml" -f "$K8S/naive.yaml" -f "$K8S/careful.yaml" >/dev/null
k wait --for=condition=Ready pod/client --timeout=120s >/dev/null
k rollout status deploy/naive --timeout=120s >/dev/null; k rollout status deploy/careful --timeout=120s >/dev/null
sleep 3
traffic naive 45; TP=$!; sleep 5
k set env deploy/naive DELAY=5 >/dev/null; k rollout status deploy/naive --timeout=180s >/dev/null
wait $TP 2>/dev/null || true
rec naive_requests "$(wc -l < "$W/naive.log")"
rec naive_failures "$(grep -c FAIL "$W/naive.log" || true)"

step "3. A careful rolling update under traffic"
sleep 3
traffic careful 60; TP=$!; sleep 5
k set env deploy/careful DELAY=5 >/dev/null; k rollout status deploy/careful --timeout=180s >/dev/null
wait $TP 2>/dev/null || true
rec careful_requests "$(wc -l < "$W/careful.log")"
rec careful_failures "$(grep -c FAIL "$W/careful.log" || true)"
rec careful_prestop "$(k get deploy careful -o jsonpath='{.spec.template.spec.containers[0].lifecycle.preStop.sleep.seconds}')"

echo; echo "results in $OUT"
