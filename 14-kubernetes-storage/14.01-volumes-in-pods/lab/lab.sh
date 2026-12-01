#!/usr/bin/env bash
# Lesson 14.01 lab: volumes in pods. Container filesystem vs emptyDir, sharing between containers,
# emptyDir's lifetime and location, medium: Memory, sizeLimit, hostPath on two nodes (and why it's
# dangerous), and a projected volume. Creates the kind cluster "vol" (2 nodes). No ports published.
# Needs: docker, kind, kubectl, jq, python3 on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq python3; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
restarts() { k get pod "$1" -o jsonpath='{.status.containerStatuses[0].restartCount}'; }
wait_restart() { local before=$2; for _ in $(seq 90); do [ "$(restarts "$1")" -gt "$before" ] && k wait --for=condition=Ready pod/"$1" --timeout=60s >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name vol --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name vol >/dev/null 2>&1; sleep 5
done
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name vol >>"$W/kind-load.log" 2>&1 && break; sleep 2; done

step "1. The container's filesystem vs an emptyDir"
k apply -f "$K8S/scratch.yaml" >/dev/null; k wait --for=condition=Ready pod/scratch --timeout=120s >/dev/null
k exec scratch -- sh -c 'echo in-container > /tmp/note; echo in-emptydir > /cache/note'
R0=$(restarts scratch); k exec scratch -- kill -TERM 1; wait_restart scratch "$R0"
rec restart_count_after_kill "$(restarts scratch)"
rec container_fs_file_after_restart "$(k exec scratch -- sh -c 'cat /tmp/note 2>/dev/null || echo gone')"
rec emptydir_file_after_restart "$(k exec scratch -- sh -c 'cat /cache/note 2>/dev/null || echo gone')"
UID1=$(k get pod scratch -o jsonpath='{.metadata.uid}')
DIR=/var/lib/kubelet/pods/$UID1/volumes/kubernetes.io~empty-dir/cache
rec emptydir_on_node "$(dk exec vol-worker sh -c "cat $DIR/note 2>/dev/null || echo missing")"
rec emptydir_fs_type "$(k exec scratch -- awk '$2=="/cache" {print $3}' /proc/mounts | sed 's/^$/(not a separate mount)/')"
k delete pod scratch --wait=true >/dev/null
rec emptydir_dir_after_pod_deleted "$(dk exec vol-worker sh -c "[ -e $DIR ] && echo present || echo deleted")"
k apply -f "$K8S/scratch.yaml" >/dev/null; k wait --for=condition=Ready pod/scratch --timeout=120s >/dev/null
rec emptydir_new_pod_same_name "$(k exec scratch -- sh -c 'ls -A /cache | wc -l') files"

step "2. Sharing files between containers"
k apply -f "$K8S/shared.yaml" >/dev/null; k wait --for=condition=Ready pod/shared --timeout=120s >/dev/null; sleep 3
A=$(k exec shared -c web -- wget -q -O- http://127.0.0.1/ | grep -o '[0-9]*'); sleep 3; B=$(k exec shared -c web -- wget -q -O- http://127.0.0.1/ | grep -o '[0-9]*')
rec web_serves_writer_file "$(k exec shared -c web -- wget -q -O- http://127.0.0.1/ | sed 's/[0-9][0-9]*/N/')"
rec web_content_changes "$( [ "$B" -gt "$A" ] && echo yes || echo no)"
rec web_mount_read_only "$(k exec shared -c web -- sh -c 'echo x > /usr/share/nginx/html/x' >/dev/null 2>&1 && echo writable || echo read-only)"

step "3. medium: Memory"
k apply -f "$K8S/memory.yaml" >/dev/null; k wait --for=condition=Ready pod/ramdisk --timeout=120s >/dev/null
rec memory_fs_type "$(k exec ramdisk -- awk '$2=="/ram" {print $3}' /proc/mounts)"
rec write_30MiB "$(k exec ramdisk -- sh -c 'dd if=/dev/zero of=/ram/a bs=1M count=30 2>/dev/null && du -m /ram/a | cut -f1') MiB"
R0=$(restarts ramdisk)
k exec ramdisk -- sh -c 'dd if=/dev/zero of=/ram/b bs=1M count=100 2>/dev/null' >/dev/null 2>&1 || true
for _ in $(seq 120); do [ "$(k get pod ramdisk -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}')" = CrashLoopBackOff ] && break; sleep 1; done
rec memory_container_restarted "$( [ "$(restarts ramdisk)" -gt "$R0" ] && echo yes || echo no)"
rec memory_pod_state "$(k get pod ramdisk -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}')"
MSG=$(k get pod ramdisk -o jsonpath='{.status.containerStatuses[0].lastState.terminated.message}'); echo "$MSG" > "$W/ramdisk-restart-message.txt"
rec memory_restart_failure "$(k get pod ramdisk -o jsonpath='{.status.containerStatuses[0].lastState.terminated.reason}'): $(echo "$MSG" | grep -qi 'oom' && echo out-of-memory || echo other)"
k delete pod ramdisk --wait=true >/dev/null; k apply -f "$K8S/memory.yaml" >/dev/null; k wait --for=condition=Ready pod/ramdisk --timeout=120s >/dev/null
rec memory_recreated_pod "$(k get pod ramdisk -o jsonpath='{.status.phase}') files=$(k exec ramdisk -- sh -c 'ls -A /ram | wc -l')"

step "4. sizeLimit"
T0=$(date +%s); k apply -f "$K8S/sizelimit.yaml" >/dev/null
for _ in $(seq 180); do [ "$(k get pod capped -o jsonpath='{.status.reason}')" = Evicted ] && break; sleep 1; done
rec sizelimit_reason "$(k get pod capped -o jsonpath='{.status.phase} {.status.reason}')"
rec sizelimit_message "$(k get pod capped -o jsonpath='{.status.message}')"
rec sizelimit_seconds_to_evict "$(( $(date +%s) - T0 ))"

step "5. hostPath"
k apply -f "$K8S/hostpath.yaml" >/dev/null; k wait --for=condition=Ready pod/host-a pod/host-b pod/host-peek --timeout=120s >/dev/null
k exec host-a -- sh -c 'echo written-by-host-a > /host/note'
rec file_on_worker_node "$(dk exec vol-worker cat /srv/hostdemo/note)"
rec host_b_sees "$(k exec host-b -- sh -c 'cat /host/note 2>/dev/null || echo nothing')"
k delete pod host-a --wait=true >/dev/null
rec file_after_pod_deleted "$(dk exec vol-worker sh -c 'cat /srv/hostdemo/note 2>/dev/null || echo gone')"
for _ in $(seq 60); do E=$(k get events --field-selector involvedObject.name=host-missing -o jsonpath='{.items[*].message}'); echo "$E" | grep -q 'hostPath type check failed' && break; sleep 1; done
rec host_missing_status "$(k get pod host-missing -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}')"
rec host_missing_event "$(echo "$E" | grep -o 'hostPath type check failed, /srv/does-not-exist.conf is not a file' | head -1)"
rec peek_kubelet_pem_files "$(k exec host-peek -- sh -c 'ls /kubelet-pki | grep -c "\.\(pem\|crt\|key\)$"')"
rec peek_containerd_socket "$(k exec host-peek -- sh -c '[ -S /run/containerd.sock ] && echo socket || echo absent')"

step "6. A projected volume"
k apply -f "$K8S/projected.yaml" >/dev/null; k wait --for=condition=Ready pod/projected --timeout=120s >/dev/null
rec projected_files "$(k exec projected -- ls /projected | paste -sd,)"
rec projected_mode "$(k exec projected -- cat /projected/mode)"
rec projected_cpu_limit "$(k exec projected -- cat /projected/cpu-limit-millicores)"
rec projected_labels "$(k exec projected -- cat /projected/labels | sort | paste -sd' ')"
TOK=$(k exec projected -- cat /projected/token)
rec token_claims "$(python3 -c 'import sys,json,base64; p=sys.argv[1].split(".")[1]; p+="="*(-len(p)%4); c=json.loads(base64.urlsafe_b64decode(p)); print("aud=%s lifetime=%ss" % (",".join(c["aud"]), c["exp"]-c["iat"]))' "$TOK")"
k label pod projected tier=frontend --overwrite >/dev/null
T0=$(date +%s); LT=timeout; for _ in $(seq 150); do k exec projected -- grep -q 'tier="frontend"' /projected/labels && { LT=$(( $(date +%s) - T0 )); break; }; sleep 1; done
rec labels_file_updated_seconds "$LT"

echo; echo "results in $OUT"
