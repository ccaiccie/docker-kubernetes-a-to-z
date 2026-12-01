#!/usr/bin/env bash
# Lesson 15.01 lab: requests, limits and QoS. QoS classes and what they become in cgroups and oom_score_adj,
# an OOMKilled container, CPU throttling, a pod the scheduler can't place, and in-place resize.
# Creates the kind cluster "res" (1 control plane + 1 worker). No ports published.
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
N=res-worker
cg() { k exec "$1" -- cat "/sys/fs/cgroup/$2"; }
hostpid() { local id; id=$(k get pod "$1" -o jsonpath='{.status.containerStatuses[0].containerID}' | sed 's|.*://||'); dk exec "$N" crictl inspect -o go-template --template '{{.info.pid}}' "$id"; }
qos_slice() { local p; p=$(hostpid "$1"); dk exec "$N" cat "/proc/$p/cgroup" | grep -o 'kubepods[a-z-]*\.slice' | tail -1; }
oomadj() { local p; p=$(hostpid "$1"); dk exec "$N" cat "/proc/$p/oom_score_adj"; }
usage() { cg "$1" cpu.stat | awk '$1=="usage_usec"{print $2}'; }
restarts() { k get pod "$1" -o jsonpath='{.status.containerStatuses[0].restartCount}'; }

for img in alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name res --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name res >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image alpine:latest --name res >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
k get pods >/dev/null; for _ in $(seq 30); do k get sa default >/dev/null 2>&1 && break; sleep 1; done

step "1. QoS classes"
k apply -f "$K8S/qos.yaml" >/dev/null
k wait --for=condition=Ready pod/qos-none pod/qos-requests pod/qos-limits-only pod/qos-equal --timeout=180s >/dev/null
for p in qos-none qos-requests qos-limits-only qos-equal; do rec "class_${p#qos-}" "$(k get pod $p -o jsonpath='{.status.qosClass}')"; done
rec limits_only_requests "$(k get pod qos-limits-only -o jsonpath='{.spec.containers[0].resources.requests.cpu} {.spec.containers[0].resources.requests.memory}')"

step "2. What the kernel sees"
for p in qos-none qos-requests qos-equal; do
  rec "memory_max_${p#qos-}" "$(cg $p memory.max)"
  rec "cpu_max_${p#qos-}" "$(cg $p cpu.max)"
  rec "cpu_weight_${p#qos-}" "$(cg $p cpu.weight)"
  rec "slice_${p#qos-}" "$(qos_slice $p)"
  rec "oom_score_adj_${p#qos-}" "$(oomadj $p)"
done

step "3. Over the memory limit: OOMKilled"
k apply -f "$K8S/oom.yaml" >/dev/null
for _ in $(seq 120); do [ "$(restarts hog 2>/dev/null || echo 0)" -ge 2 ] && break; sleep 1; done
rec hog_restarts_at_least_2 "$( [ "$(restarts hog)" -ge 2 ] && echo yes || echo no)"
rec hog_last_reason "$(k get pod hog -o jsonpath='{.status.containerStatuses[0].lastState.terminated.reason}')"
rec hog_last_exit "$(k get pod hog -o jsonpath='{.status.containerStatuses[0].lastState.terminated.exitCode}')"
for _ in $(seq 120); do [ "$(k get pod hog -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}')" = CrashLoopBackOff ] && break; sleep 1; done
rec hog_state "$(k get pod hog -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}')"
rec hog_pod_phase "$(k get pod hog -o jsonpath='{.status.phase}')"
k delete pod hog --wait=false >/dev/null

step "4. Over the CPU limit: throttled, not killed"
k apply -f "$K8S/cpu.yaml" >/dev/null; k wait --for=condition=Ready pod/spin-limited pod/spin-free --timeout=120s >/dev/null; sleep 5
L1=$(usage spin-limited); F1=$(usage spin-free); T1=$(date +%s%N); sleep 20
L2=$(usage spin-limited); F2=$(usage spin-free); T2=$(date +%s%N)
WALL=$(( (T2 - T1) / 1000 ))
rec limited_cores "$(awk -v d=$((L2-L1)) -v w=$WALL 'BEGIN{printf "%.2f", d/w}')"
rec free_cores "$(awk -v d=$((F2-F1)) -v w=$WALL 'BEGIN{printf "%.2f", d/w}')"
rec limited_cpu_max "$(cg spin-limited cpu.max)"
rec limited_throttled_periods "$(cg spin-limited cpu.stat | awk '$1=="nr_throttled"{print ($2>0)?"yes":"no"}')"
rec free_throttled_periods "$(cg spin-free cpu.stat | awk '$1=="nr_throttled"{print ($2>0)?"yes":"no"}')"
rec limited_restarts "$(restarts spin-limited)"
k delete pod spin-limited spin-free --wait=false >/dev/null

step "5. Requests are what the scheduler counts"
k apply -f "$K8S/huge.yaml" >/dev/null
E=""; for _ in $(seq 60); do E=$(k get events --field-selector involvedObject.name=too-big,reason=FailedScheduling -o jsonpath='{.items[*].message}'); [ -n "$E" ] && break; sleep 1; done
rec too_big_phase "$(k get pod too-big -o jsonpath='{.status.phase}')"
rec too_big_reason "$(echo "$E" | grep -o 'Insufficient cpu' | head -1)"
k delete pod too-big --wait=false >/dev/null

step "6. In-place resize"
k apply -f "$K8S/resize.yaml" >/dev/null; k wait --for=condition=Ready pod/resizable --timeout=120s >/dev/null
rec resize_before "$(cg resizable cpu.max) / $(cg resizable memory.max)"
k patch pod resizable --subresource resize -p '{"spec":{"containers":[{"name":"app","resources":{"requests":{"cpu":"200m"},"limits":{"cpu":"400m"}}}]}}' >/dev/null
for _ in $(seq 60); do [ "$(cg resizable cpu.max 2>/dev/null)" = "40000 100000" ] && break; sleep 1; done
rec cpu_resize "$(cg resizable cpu.max) restarts=$(restarts resizable)"
k patch pod resizable --subresource resize -p '{"spec":{"containers":[{"name":"app","resources":{"requests":{"memory":"128Mi"},"limits":{"memory":"128Mi"}}}]}}' >/dev/null
for _ in $(seq 90); do [ "$(restarts resizable)" -ge 1 ] && k wait --for=condition=Ready pod/resizable --timeout=60s >/dev/null 2>&1 && [ "$(cg resizable memory.max 2>/dev/null)" = 134217728 ] && break; sleep 1; done
rec memory_resize "$(cg resizable memory.max) restarts=$(restarts resizable)"
rec status_resources "$(k get pod resizable -o jsonpath='{.status.containerStatuses[0].resources.limits.cpu} {.status.containerStatuses[0].resources.limits.memory}')"
X=$(k patch pod resizable -p '{"spec":{"containers":[{"name":"app","resources":{"limits":{"cpu":"500m"}}}]}}' 2>&1 || true)
rec patch_without_subresource "$(echo "$X" | grep -o 'Forbidden' | head -1)"

echo; echo "results in $OUT"
