#!/usr/bin/env bash
# Lesson 18.03 lab: troubleshooting pods. Builds a gallery of broken pods (a crash loop, a missing
# executable, an OOM kill, a missing Secret, an unpullable image, four kinds of Pending) and records
# the exact status and event text each one produces. Then kubectl debug: an ephemeral container in a
# pod with no shell, a debug copy of a crashing pod, and a node debugger.
# Creates the kind cluster "debug" (1 node). No ports published.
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
N=debug-control-plane
cs() { k get pod "$1" -o jsonpath="{.status.containerStatuses[0].$2}"; }
waiting() { cs "$1" state.waiting.reason; }
events() { k get events --field-selector involvedObject.name="$1" -o jsonpath='{range .items[*]}{.reason}: {.message}{"\n"}{end}'; }
wait_event() { local E; for _ in $(seq 90); do E=$(events "$1"); echo "$E" | grep -q -- "$2" && { echo "$E" | grep -o -- "$2" | head -1; return 0; }; sleep 1; done; echo "no event: $2"; }

for img in alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name debug --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name debug >/dev/null 2>&1; sleep 5
done
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image alpine:latest --name debug >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
for _ in $(seq 30); do k get sa default >/dev/null 2>&1 && break; sleep 1; done

step "1. Containers that crash"
k apply -f "$K8S/crashes.yaml" >/dev/null
for _ in $(seq 120); do [ "$(waiting exits-1)" = CrashLoopBackOff ] && [ "$(waiting oom)" = CrashLoopBackOff ] && [ -n "$(cs no-such-cmd lastState.terminated.reason)" ] && break; sleep 1; done
X=""; M=""; for _ in $(seq 60); do X=$(waiting exits-1); M=$(cs exits-1 state.waiting.message); [ "$X" = CrashLoopBackOff ] && [ -n "$M" ] && break; sleep 1; done
rec exits1_status "$X"
rec exits1_last "$(cs exits-1 lastState.terminated.reason) exit=$(cs exits-1 lastState.terminated.exitCode)"
P=""; for _ in $(seq 30); do P=$(k logs exits-1 --previous 2>&1 || true); echo "$P" | grep -q 'connection refused' && break; sleep 1; done
rec exits1_previous "$(echo "$P" | grep -o 'error: connection refused' | head -1)"
rec exits1_backoff_msg "$(echo "$M" | grep -o 'back-off [0-9a-z]* restarting failed container' | sed 's/back-off [0-9a-z]*/back-off N/' | head -1)"
rec nocmd_last "$(cs no-such-cmd lastState.terminated.reason) exit=$(cs no-such-cmd lastState.terminated.exitCode)"
rec nocmd_message "$(cs no-such-cmd lastState.terminated.message | grep -o 'exec: "/app/server": stat /app/server: no such file or directory' | head -1)"
rec oom_last "$(cs oom lastState.terminated.reason) exit=$(cs oom lastState.terminated.exitCode)"

step "2. Configuration that doesn't exist"
k apply -f "$K8S/config-errors.yaml" >/dev/null
for _ in $(seq 60); do [ "$(waiting missing-secret)" = CreateContainerConfigError ] && break; sleep 1; done
rec secret_status "$(waiting missing-secret)"
rec secret_message "$(cs missing-secret state.waiting.message)"
rec registry_event "$(wait_event bad-registry 'lookup registry.invalid')"
for _ in $(seq 60); do waiting bad-registry | grep -q ImagePullBackOff && break; sleep 1; done
rec registry_status "$(waiting bad-registry)"

step "3. Pods that stay Pending"
k apply -f "$K8S/pending.yaml" >/dev/null
rec too_big "$(wait_event too-big 'Insufficient cpu')"
rec wrong_node "$(wait_event wrong-node "didn't match Pod's node affinity/selector")"
rec no_volume "$(wait_event no-volume 'persistentvolumeclaim "does-not-exist" not found')"
k taint node $N maintenance=true:NoSchedule >/dev/null
k apply -f "$K8S/untolerated.yaml" >/dev/null
rec untolerated "$(wait_event untolerated 'untolerated taint(s)')"
rec pending_phases "$(for p in too-big wrong-node no-volume untolerated; do k get pod $p -o jsonpath='{.status.phase} '; done | sed 's/ $//')"
k taint node $N maintenance=true:NoSchedule- >/dev/null
k wait --for=condition=Ready pod/untolerated --timeout=120s >/dev/null
rec untolerated_after_untaint "$(k get pod untolerated -o jsonpath='{.status.phase}')"

step "4. kubectl debug: an ephemeral container"
k apply -f "$K8S/distroless.yaml" >/dev/null; k wait --for=condition=Ready pod/no-shell --timeout=120s >/dev/null
rec exec_no_shell "$(k exec no-shell -- sh 2>&1 | grep -o 'executable file not found in $PATH' | head -1)"
k debug no-shell --image=alpine:latest --target=app -c dbg -- sleep 3600 >/dev/null 2>&1
for _ in $(seq 60); do [ "$(k get pod no-shell -o jsonpath='{.status.ephemeralContainerStatuses[0].state.running.startedAt}')" != "" ] && break; sleep 1; done
rec ephemeral_count "$(k get pod no-shell -o json | jq '.spec.ephemeralContainers | length')"
rec target_process "$(k exec no-shell -c dbg -- ps -o pid,args | awk '$2 ~ /pause/ {print "PID " $1 ": " $2}' | head -1)"
rec ephemeral_fs "$(k exec no-shell -c dbg -- sh -c 'ls /proc/1/root/ | wc -l' | awk '{print ($1>0)?"target filesystem via /proc/1/root":"none"}')"
rec restart_count_unchanged "$(cs no-shell restartCount)"

step "5. kubectl debug: a copy of a crashing pod"
k debug exits-1 --copy-to=exits-1-debug --container=app -- sleep 3600 >/dev/null 2>&1
k wait --for=condition=Ready pod/exits-1-debug --timeout=120s >/dev/null
rec copy_phase "$(k get pod exits-1-debug -o jsonpath='{.status.phase}')"
rec copy_command "$(k get pod exits-1-debug -o jsonpath='{.spec.containers[0].command}' | jq -r 'join(" ")' 2>/dev/null || k get pod exits-1-debug -o jsonpath='{.spec.containers[0].args}')"
rec original_still_crashing "$( [ "$(cs exits-1 restartCount)" -ge 2 ] && echo "yes (restarts >= 2)" || echo no)"

step "6. kubectl debug: the node"
k debug node/$N --image=alpine:latest -- sleep 3600 2>&1 | cat > "$W/node-debug.txt"
NP=$(grep -o 'node-debugger-[a-z0-9-]*' "$W/node-debug.txt" | head -1)
k wait --for=condition=Ready pod/"$NP" --timeout=120s >/dev/null
rec node_debugger_host_root "$(k exec "$NP" -- ls /host/etc/kubernetes/manifests | grep -c 'kube-apiserver.yaml')"
rec node_debugger_hostpid "$(k get pod "$NP" -o jsonpath='{.spec.hostPID} {.spec.hostNetwork}')"
rec node_debugger_node "$(k get pod "$NP" -o jsonpath='{.spec.nodeName}')"
k delete pod "$NP" --wait=false >/dev/null

echo; echo "results in $OUT"
