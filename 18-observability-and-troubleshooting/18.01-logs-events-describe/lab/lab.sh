#!/usr/bin/env bash
# Lesson 18.01 lab: logs, events and describe. Container logs and their options, where the kubelet
# keeps them on the node and how they rotate, logs of a crashed container, logs that are never
# captured, logs that disappear with the pod, events and their lifetime, describe, and the logs of
# the control plane and the kubelet itself.
# Creates the kind cluster "obs" (1 node). No ports published.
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
N=obs-control-plane

for img in alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name obs --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name obs >/dev/null 2>&1; sleep 5
done
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image alpine:latest --name obs >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
for _ in $(seq 30); do k get sa default >/dev/null 2>&1 && break; sleep 1; done

step "1. kubectl logs"
k apply -f "$K8S/chatty.yaml" >/dev/null; k wait --for=condition=Ready pod/chatty --timeout=120s >/dev/null; sleep 12
rec need_container_flag "$(k logs chatty 2>&1 | grep -o 'Defaulted container "app" out of: app, filelogger' | head -1)"
rec stdout_and_stderr "$(k logs chatty -c app --tail=4 | grep -c 'line') of 4 lines are out+err"
rec has_out "$(k logs chatty -c app --tail=10 | grep -c '^out line') out"
rec has_err "$(k logs chatty -c app --tail=10 | grep -c '^err line') err"
rec tail_3 "$(k logs chatty -c app --tail=3 | wc -l)"
rec timestamps "$(k logs chatty -c app --tail=1 --timestamps | grep -cE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z ')"
rec since_5s "$( [ "$(k logs chatty -c app --since=5s | wc -l)" -le 14 ] && echo 'only recent lines' || echo all)"
rec all_containers "$(k logs chatty --all-containers --tail=1 --prefix | sed -E 's#^\[pod/chatty/([a-z]+)\].*#\1#' | sort -u | paste -sd,)"
rec filelogger_logs "$(k logs chatty -c filelogger | wc -l) lines"
rec file_inside "$(k exec chatty -c filelogger -- sh -c 'wc -l < /var/log/app.log' | awk '{print ($1>5)?"lines in /var/log/app.log":"none"}')"

step "2. Where the logs live on the node"
UID1=$(k get pod chatty -o jsonpath='{.metadata.uid}')
D=/var/log/pods/default_chatty_$UID1/app
rec log_dir "$(dk exec $N sh -c "ls $D" | paste -sd,)"
rec cri_format "$(dk exec $N sh -c "tail -1 $D/0.log" | sed -E 's/^[0-9T:.+-]+Z? (stdout|stderr) ([FP]) .*/<timestamp> <stdout|stderr> \2 <line>/')"
rec containers_symlink "$(dk exec $N sh -c 'ls -l /var/log/containers/ | grep -c "chatty_default_app-"')"
rec kubelet_rotation "$(k get --raw /api/v1/nodes/$N/proxy/configz | jq -r '.kubeletconfig | "containerLogMaxSize=\(.containerLogMaxSize) containerLogMaxFiles=\(.containerLogMaxFiles)"')"

step "3. A crashing container: --previous"
k apply -f "$K8S/crasher.yaml" >/dev/null
for _ in $(seq 90); do [ "$(k get pod crasher -o jsonpath='{.status.containerStatuses[0].restartCount}')" -ge 2 ] && break; sleep 1; done
rec crasher_state "$(k get pod crasher -o jsonpath='{.status.containerStatuses[0].lastState.terminated.reason} exit={.status.containerStatuses[0].lastState.terminated.exitCode}')"
P=""; for _ in $(seq 30); do P=$(k logs crasher --previous 2>&1 || true); echo "$P" | grep -q FATAL && break; sleep 1; done
rec previous_logs "$(echo "$P" | grep -o 'FATAL: config file /etc/app.conf not found' | head -1)"
rec message_default_policy "$(k get pod crasher -o jsonpath='{.status.containerStatuses[0].lastState.terminated.message}' | wc -c | awk '{print ($1>1)?"present":"empty"}')"
for _ in $(seq 60); do [ -n "$(k get pod crasher-msg -o jsonpath='{.status.containerStatuses[0].lastState.terminated.message}')" ] && break; sleep 1; done
rec message_fallback_policy "$(k get pod crasher-msg -o jsonpath='{.status.containerStatuses[0].lastState.terminated.message}' | grep -o 'FATAL: config file /etc/app.conf not found' | head -1)"

step "4. Logs disappear with the pod"
k delete pod crasher crasher-msg --wait=true >/dev/null
rec logs_after_delete "$(k logs crasher 2>&1 | grep -o 'pods "crasher" not found' | head -1)"


step "5. Events"
k apply -f "$K8S/broken.yaml" >/dev/null
E=""; for _ in $(seq 90); do E=$(k get events --field-selector involvedObject.name=badimage -o jsonpath='{range .items[*]}{.reason}{"\n"}{end}'); echo "$E" | grep -q 'BackOff' && break; sleep 1; done
rec badimage_reasons "$(echo "$E" | sort -u | grep -E 'Scheduled|Pulling|Failed|BackOff' | paste -sd,)"
rec badimage_status "$(k get pod badimage -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}' | grep -qE 'ErrImagePull|ImagePullBackOff' && echo 'ErrImagePull or ImagePullBackOff' || echo other)"
E=""; for _ in $(seq 60); do E=$(k get events --field-selector involvedObject.name=missingcm,reason=FailedMount -o jsonpath='{.items[*].message}'); [ -n "$E" ] && break; sleep 1; done
rec missingcm_event "$(echo "$E" | grep -o 'configmap "does-not-exist" not found' | head -1)"
rec missingcm_status "$(k get pod missingcm -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}')"
rec warnings_only "$(k get events --field-selector type=Warning -o jsonpath='{range .items[*]}{.involvedObject.name}{"\n"}{end}' | sort -u | grep -xE 'badimage|missingcm|crasher' | paste -sd,)"
rec kubectl_events_for "$(k events --for pod/badimage 2>/dev/null | grep -c 'Pulling\|Failed\|BackOff' | awk '{print ($1>0)?"works":"empty"}')"
X=$(k -n kube-system get pod kube-apiserver-$N -o json | jq -r '.spec.containers[0].command[]' | grep -- '--event-ttl' || true); rec event_ttl "${X:-not set (default 1h)}"

step "6. describe"
k describe pod missingcm 2>&1 | cat > "$W/describe-missingcm.txt" || true
rec describe_sections "$(grep -E '^(Name|Namespace|Node|Status|Containers|Conditions|Volumes|Events):' "$W/describe-missingcm.txt" | cut -d: -f1 | paste -sd,)"
rec describe_waiting "$(grep -A1 -E '^\s+State:' "$W/describe-missingcm.txt" | grep -o 'Reason: *ContainerCreating' | sed 's/ *//g' | head -1)"
rec describe_has_events "$(grep -A20 '^Events:' "$W/describe-missingcm.txt" | grep -c 'FailedMount' | awk '{print ($1>0)?"FailedMount in Events":"no"}')"

step "7. The control plane and the kubelet"
rec apiserver_logs "$(k -n kube-system logs kube-apiserver-$N --tail=200 2>/dev/null | wc -l | awk '{print ($1>0)?"available":"none"}')"
rec scheduler_pod "$(k -n kube-system get pod kube-scheduler-$N -o jsonpath='{.status.phase}')"
rec kubelet_journal "$(dk exec $N sh -c 'journalctl -u kubelet --no-pager -n 200 2>/dev/null | grep -c . ' | awk '{print ($1>0)?"journald":"none"}')"
rec kubelet_not_a_pod "$(k -n kube-system get pods --no-headers | grep -c kubelet || true)"

echo; echo "results in $OUT"
