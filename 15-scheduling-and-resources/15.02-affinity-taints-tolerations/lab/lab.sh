#!/usr/bin/env bash
# Lesson 15.02 lab: controlling where pods run. The control-plane taint, nodeSelector, required and
# preferred node affinity, pod anti-affinity and affinity, NoSchedule and NoExecute taints with
# tolerations (and tolerationSeconds), and topology spread constraints across two zones.
# Creates the kind cluster "sched" (1 control plane + 3 workers). No ports published.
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
node_of() { k get pod "$1" -o jsonpath='{.spec.nodeName}'; }
# nodes used by the running pods of app=$1, sorted and de-duplicated
nodes_of() { k get pods -l app="$1" --field-selector=status.phase=Running -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | sort -u | paste -sd,; }
count_on() { k get pods -l app="$1" --field-selector=status.phase=Running -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | grep -cx "$2" || true; }
running() { k get pods -l app="$1" --field-selector=status.phase=Running --no-headers 2>/dev/null | wc -l; }
event() { local E; for _ in $(seq 60); do E=$(k get events --field-selector involvedObject.name="$1",reason=FailedScheduling -o jsonpath='{.items[*].message}'); echo "$E" | grep -q "$2" && { echo "$E" | grep -o "$2" | head -1; return 0; }; sleep 1; done; echo "no event: $2"; }
rollout() { k rollout status deploy/"$1" --timeout=180s >/dev/null; }

for img in alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name sched --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name sched >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 4 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 4 ] || { echo "only $(k get nodes --no-headers | wc -l) of 4 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image alpine:latest --name sched >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
for _ in $(seq 30); do k get sa default >/dev/null 2>&1 && break; sleep 1; done

step "1. Nodes, labels and the control-plane taint"
rec zones "$(k get nodes -L topology.kubernetes.io/zone --no-headers | awk '$1 ~ /worker/ {print $1 "=" $6}' | paste -sd,)"
rec control_plane_taint "$(k get node sched-control-plane -o jsonpath='{range .spec.taints[*]}{.key}:{.effect}{end}')"
k apply -f "$K8S/plain.yaml" >/dev/null; rollout plain
rec plain_on_control_plane "$(count_on plain sched-control-plane)"
rec plain_nodes "$(nodes_of plain)"
k delete -f "$K8S/plain.yaml" --wait=true >/dev/null

step "2. nodeSelector"
k apply -f "$K8S/node-selector.yaml" >/dev/null; k wait --for=condition=Ready pod/ssd-pod --timeout=120s >/dev/null
rec ssd_pod_node "$(node_of ssd-pod)"
rec nvme_pod_event "$(event nvme-pod "didn't match Pod's node affinity/selector")"
rec nvme_pod_phase "$(k get pod nvme-pod -o jsonpath='{.status.phase}')"

step "3. Node affinity: required and preferred"
k apply -f "$K8S/required-affinity.yaml" >/dev/null; rollout zone-a
rec zone_a_nodes "$(nodes_of zone-a)"
k apply -f "$K8S/preferred-affinity.yaml" >/dev/null; k wait --for=condition=Ready pod/prefer-ssd pod/prefer-nvme --timeout=120s >/dev/null
rec prefer_ssd_node "$(node_of prefer-ssd)"
rec prefer_nvme_phase "$(k get pod prefer-nvme -o jsonpath='{.status.phase}')"
k label node sched-worker2 topology.kubernetes.io/zone=zone-b --overwrite >/dev/null; sleep 5
rec ignored_during_execution "$( [ "$(count_on zone-a sched-worker2)" -ge 1 ] && echo 'pods keep running on sched-worker2 (now zone-b)' || echo 'none on sched-worker2')"
rec zone_a_running_after_relabel "$(running zone-a)"
k label node sched-worker2 topology.kubernetes.io/zone=zone-a --overwrite >/dev/null
k delete -f "$K8S/required-affinity.yaml" -f "$K8S/preferred-affinity.yaml" --wait=true >/dev/null

step "4. Pod anti-affinity and affinity"
k apply -f "$K8S/anti-affinity.yaml" >/dev/null; rollout web
rec web_nodes "$(nodes_of web)"
k scale deploy web --replicas=4 >/dev/null; sleep 5
P=$(k get pods -l app=web --field-selector=status.phase=Pending -o jsonpath='{.items[0].metadata.name}')
rec web_4th_replica "$(k get pod "$P" -o jsonpath='{.status.phase}')"
rec web_4th_event "$(event "$P" "didn't match pod anti-affinity rules")"
rec web_running "$(running web)"
k scale deploy web --replicas=3 >/dev/null
k apply -f "$K8S/pod-affinity.yaml" >/dev/null; k wait --for=condition=Ready pod/cache --timeout=120s >/dev/null
rec cache_with_ssd_pod "$( [ "$(node_of cache)" = "$(node_of ssd-pod)" ] && echo "same node ($(node_of cache))" || echo different)"
k delete -f "$K8S/anti-affinity.yaml" -f "$K8S/pod-affinity.yaml" -f "$K8S/node-selector.yaml" --wait=true >/dev/null

step "5. Taints and tolerations: NoSchedule"
k taint node sched-worker3 dedicated=gpu:NoSchedule >/dev/null
k apply -f "$K8S/plain.yaml" >/dev/null; rollout plain
rec plain_on_tainted "$(count_on plain sched-worker3)"
rec plain_nodes_tainted "$(nodes_of plain)"
k apply -f "$K8S/toleration.yaml" >/dev/null; k wait --for=condition=Ready pod/gpu-job --timeout=120s >/dev/null
rec gpu_job_node "$(node_of gpu-job)"
k delete -f "$K8S/plain.yaml" -f "$K8S/toleration.yaml" --wait=true >/dev/null
k taint node sched-worker3 dedicated=gpu:NoSchedule- >/dev/null

step "6. NoExecute and tolerationSeconds"
k apply -f "$K8S/noexecute.yaml" >/dev/null; k wait --for=condition=Ready pod/victim pod/patient pod/stayer --timeout=120s >/dev/null
T0=$(date +%s); k taint node sched-worker2 maintenance=true:NoExecute >/dev/null
for _ in $(seq 30); do k get pod victim >/dev/null 2>&1 || break; sleep 1; done
rec victim_gone_seconds "$(( $(date +%s) - T0 ))"
sleep 3; rec patient_after_5s "$(k get pod patient -o jsonpath='{.status.phase}' 2>/dev/null || echo gone)"
for _ in $(seq 90); do k get pod patient >/dev/null 2>&1 || break; sleep 1; done
rec patient_gone_seconds "$(( $(date +%s) - T0 ))"
rec stayer_after "$(k get pod stayer -o jsonpath='{.status.phase}' 2>/dev/null || echo gone)"
k delete pod stayer --wait=true >/dev/null
k taint node sched-worker2 maintenance=true:NoExecute- >/dev/null

step "7. Topology spread constraints"
k apply -f "$K8S/spread.yaml" >/dev/null; rollout spread
zone_counts() { local a=0 b=0; for n in $(k get pods -l app=spread --field-selector=status.phase=Running -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}'); do case $n in sched-worker3) b=$((b+1));; *) a=$((a+1));; esac; done; echo "zone-a=$a zone-b=$b"; }
rec spread_6 "$(zone_counts)"
k cordon sched-worker3 >/dev/null; k scale deploy spread --replicas=8 >/dev/null; sleep 8
rec spread_8_zone_b_cordoned "running=$(running spread) pending=$(k get pods -l app=spread --field-selector=status.phase=Pending --no-headers | wc -l)"
P=$(k get pods -l app=spread --field-selector=status.phase=Pending -o jsonpath='{.items[0].metadata.name}')
rec spread_pending_event "$(event "$P" "didn't match pod topology spread constraints")"
k uncordon sched-worker3 >/dev/null; rollout spread
rec spread_8_after_uncordon "$(zone_counts)"
k scale deploy spread --replicas=9 >/dev/null; rollout spread
rec spread_9_skew "$(zone_counts | awk -F'[= ]' '{d=$2-$4; if (d<0) d=-d; print d}')"

echo; echo "results in $OUT"
