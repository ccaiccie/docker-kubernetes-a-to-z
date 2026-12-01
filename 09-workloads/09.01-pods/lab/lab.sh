#!/usr/bin/env bash
# Lesson 09.01 lab: pods. Multi-container pods, the pause sandbox, init containers, native vs
# classic sidecars, restart policies, what you can't change, and ephemeral debug containers.
# Creates the kind cluster "pod" with its own kubeconfig in work/. No ports published.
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
now() { date +%s.%N; }
secs() { printf '%.1f' "$(echo "$2 - $1" | bc)"; }
status() { k get pod "$1" --no-headers 2>/dev/null | awk '{print $3}'; }
NODE=pod-control-plane

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
kd create cluster --name pod --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >/dev/null 2>&1
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name pod >>"$W/kind-load.log" 2>&1 && break; sleep 2; done

step "1. Two containers, one pod"
k apply -f "$K8S/two-containers.yaml" >/dev/null; k wait --for=condition=Ready pod/duo --timeout=120s >/dev/null
rec duo_ready "$(k get pod duo --no-headers | awk '{print $2}')"
rec duo_containers "$(k get pod duo -o jsonpath='{.spec.containers[*].name}')"
rec duo_pod_ips "$(k get pod duo -o jsonpath='{.status.podIPs[*].ip}' | wc -w)"
sleep 2
rec writer_sees_web_on_localhost "$(k exec duo -c writer -- wget -q -O- http://localhost/ | sed 's/ at [0-9:]*$//')"
rec same_hostname "$( [ "$(k exec duo -c web -- hostname)" = "$(k exec duo -c writer -- hostname)" ] && echo yes || echo no)"
rec sandboxes_for_duo "$(dk exec $NODE crictl pods --name duo -q | wc -l)"
rec containers_for_duo "$(dk exec $NODE crictl ps --pod "$(dk exec $NODE crictl pods --name duo -q)" -q | wc -l)"
rec pause_image "$(dk exec $NODE crictl images -o json | jq -r '[.images[].repoTags[]? | select(test("pause"))] | .[0]' | sed 's#.*/##')"

step "2. Init containers"
k apply -f "$K8S/init.yaml" >/dev/null
for _ in $(seq 60); do [ "$(status init-demo)" = "Init:1/2" ] && break; sleep 0.5; done
rec init_status_waiting "$(status init-demo)"
rec init_phase_waiting "$(k get pod init-demo -o jsonpath='{.status.phase}')"
rec init_states "$(k get pod init-demo -o json | jq -r '[.status.initContainerStatuses[] | "\(.name):\(.state|keys[0])"] | join(",")')"
rec init_app_state "$(k get pod init-demo -o json | jq -r '.status.containerStatuses[0].state.waiting.reason')"
for _ in $(seq 60); do k logs init-demo -c wait-for-db 2>/dev/null | grep -q 'waiting for pod-db' && break; sleep 0.5; done
rec waiting_log "$(k logs init-demo -c wait-for-db 2>/dev/null | grep -m1 -o 'waiting for pod-db')"
s=$(now); k apply -f "$K8S/db-service.yaml" >/dev/null
k wait --for=condition=Ready pod/init-demo --timeout=120s >/dev/null; e=$(now)
rec ready_after_service_s "$(secs "$s" "$e")"
rec app_read_config "$(k logs init-demo -c app | head -1)"
k apply -f "$K8S/init-fails.yaml" >/dev/null
seen=""; for _ in $(seq 120); do st=$(status init-fails); seen="$seen $st"; case "$st" in Init:CrashLoopBackOff) break;; esac; sleep 0.5; done
rec init_fails_statuses_seen "$(echo $seen | tr ' ' '\n' | grep '^Init:' | awk '!s[$0]++' | paste -sd, -)"
rec init_fails_restarts_ge1 "$( [ "$(k get pod init-fails -o jsonpath='{.status.initContainerStatuses[0].restartCount}')" -ge 1 ] && echo yes || echo no)"
rec init_fails_app_state "$(k get pod init-fails -o json | jq -r '.status.containerStatuses[0].state.waiting.reason')"
rec init_fails_log "$(k logs init-fails -c check --tail=1 2>/dev/null)"

step "3. Sidecars: classic vs native, in a Job"
s=$(now); k apply -f "$K8S/jobs-sidecar.yaml" >/dev/null
k wait --for=condition=Complete job/job-native --timeout=120s >/dev/null; e=$(now)
rec native_job_complete_s "$(secs "$s" "$e")"
sleep 10
rec native_job "$(k get job job-native -o jsonpath='succeeded={.status.succeeded}')"
rec native_pod_phase "$(k get pods -l job-name=job-native -o jsonpath='{.items[0].status.phase}')"
rec native_sidecar_saw "$(k logs job/job-native -c log-shipper | grep -c '^step ')"
rec classic_job "$(k get job job-classic -o jsonpath='succeeded={.status.succeeded} active={.status.active}')"
rec classic_pod "$(k get pods -l job-name=job-classic --no-headers | awk '{print $2" "$3}')"
rec classic_main_state "$(k get pods -l job-name=job-classic -o json | jq -r '.items[0].status.containerStatuses[] | select(.name=="main") | .state | keys[0]')"
k delete job job-classic --wait=false >/dev/null

step "4. Restart policies"
k apply -f "$K8S/restart-policies.yaml" >/dev/null
sleep 40
for p in fail-always fail-onfailure fail-never ok-always ok-onfailure ok-never; do
  rec "rp_$p" "$(k get pod $p -o json | jq -r '"phase=\(.status.phase) restarts=\(.status.containerStatuses[0].restartCount) exit=\(.status.containerStatuses[0].lastState.terminated.exitCode // .status.containerStatuses[0].state.terminated.exitCode)"')"
done
rec rp_status_column "$(k get pods fail-always ok-always --no-headers | awk '{print $1":"$3}' | paste -sd, -)"

step "5. What you can't change in a running pod"
rec change_command "$(k patch pod duo --type=json -p '[{"op":"replace","path":"/spec/containers/1/command","value":["sh","-c","true"]}]' 2>&1 | grep -o -m1 'Forbidden: pod updates may not change fields other than' || true)"
rec change_image_allowed "$(k patch pod duo --type=json -p '[{"op":"replace","path":"/spec/containers/0/image","value":"nginx:alpine"}]' >/dev/null 2>&1 && echo yes || echo no)"

step "6. Ephemeral debug containers"
k debug duo --image=alpine:latest --image-pull-policy=IfNotPresent --target=web --container=dbg -- sh -c 'ps -o pid,comm' >/dev/null
for _ in $(seq 60); do [ "$(k get pod duo -o jsonpath='{.status.ephemeralContainerStatuses[0].state.terminated.reason}')" = Completed ] && break; sleep 0.5; done
rec ephemeral_containers "$(k get pod duo -o jsonpath='{.spec.ephemeralContainers[*].name}')"
rec debug_sees_nginx "$(k logs duo -c dbg | grep -c nginx || true)"
rec duo_still_ready "$(k get pod duo --no-headers | awk '{print $2}')"

echo
echo "Results saved to $OUT. Run ./verify.sh next. The cluster is still running:"
echo "   export KUBECONFIG=$KUBECONFIG; kubectl get pods"
echo "Run ./cleanup.sh to delete it."
