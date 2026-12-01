#!/usr/bin/env bash
# Lesson 15.03 lab: ResourceQuota and LimitRange in a namespace "team-a". A quota that demands
# requests and limits, a LimitRange that supplies defaults and bounds, a Deployment that runs out of
# quota, object-count quotas, lowering a quota below current use, and a PriorityClass-scoped quota.
# Creates the kind cluster "quota" (1 node). No ports published.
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
n() { kubectl -n team-a "$@"; }
try() { local X; X=$("$@" 2>&1) && echo "accepted" || echo "$X"; }
used() { n get resourcequota compute -o json | jq -r --arg k "$1" '.status.used[$k] // ""'; }

for img in alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name quota --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name quota >/dev/null 2>&1; sleep 5
done
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image alpine:latest --name quota >>"$W/kind-load.log" 2>&1 && break; sleep 2; done

step "1. A quota on its own"
k apply -f "$K8S/namespace.yaml" >/dev/null
for _ in $(seq 30); do n get sa default >/dev/null 2>&1 && break; sleep 1; done
n apply -f "$K8S/quota.yaml" >/dev/null
for _ in $(seq 30); do [ -n "$(used pods)" ] && break; sleep 1; done
rec quota_hard "$(n get resourcequota compute -o json | jq -c '.status.hard')"
rec quota_used_empty "requests.cpu=$(used requests.cpu) pods=$(used pods)"
R=$(try n apply -f "$K8S/bare-pod.yaml"); echo "$R" > "$W/bare-without-limitrange.txt"
rec bare_pod_without_limitrange "$(echo "$R" | grep -o 'Forbidden' | head -1)"
rec bare_pod_message "$(echo "$R" | grep -o 'failed quota: compute: must specify .*' | head -1)"

step "2. A LimitRange supplies defaults"
n apply -f "$K8S/limitrange.yaml" >/dev/null
rec bare_pod_with_limitrange "$(try n apply -f "$K8S/bare-pod.yaml" | grep -o 'accepted\|created\|Forbidden' | head -1)"
n wait --for=condition=Ready pod/bare --timeout=120s >/dev/null
rec bare_requests "$(n get pod bare -o jsonpath='{.spec.containers[0].resources.requests.cpu} {.spec.containers[0].resources.requests.memory}')"
rec bare_limits "$(n get pod bare -o jsonpath='{.spec.containers[0].resources.limits.cpu} {.spec.containers[0].resources.limits.memory}')"
rec bare_annotation "$(n get pod bare -o jsonpath='{.metadata.annotations.kubernetes\.io/limit-ranger}' | grep -o 'LimitRanger plugin set: .*' | head -1)"
rec bare_qos "$(n get pod bare -o jsonpath='{.status.qosClass}')"
rec quota_used_after_bare "requests.cpu=$(used requests.cpu) limits.cpu=$(used limits.cpu) pods=$(used pods)"

step "3. LimitRange bounds"
R=$(try n apply -f "$K8S/greedy-pod.yaml"); rec greedy_pod "$(echo "$R" | grep -o 'maximum cpu usage per Container is 1, but limit is 2' | head -1)"
R=$(try n apply -f "$K8S/request-only-pod.yaml"); rec request_only_pod "$(echo "$R" | grep -o 'must be less than or equal to cpu limit' | head -1)"

step "4. A Deployment runs out of quota"
n apply -f "$K8S/app.yaml" >/dev/null
for _ in $(seq 90); do [ "$(n get deploy app -o jsonpath='{.status.readyReplicas}')" = 3 ] && break; sleep 1; done; sleep 5
rec app_ready "$(n get deploy app -o jsonpath='{.status.readyReplicas}')/$(n get deploy app -o jsonpath='{.spec.replicas}')"
RS=$(n get rs -l app=app -o jsonpath='{.items[0].metadata.name}')
E=""; for _ in $(seq 60); do E=$(n get events --field-selector involvedObject.name="$RS",reason=FailedCreate -o jsonpath='{.items[*].message}'); [ -n "$E" ] && break; sleep 1; done
rec app_event "$(echo "$E" | grep -o 'exceeded quota: compute, requested: requests.cpu=250m, used: requests.cpu=850m, limited: requests.cpu=1' | head -1)"
rec app_condition "$(n get deploy app -o jsonpath='{.status.conditions[?(@.type=="ReplicaFailure")].reason}')"
rec quota_used_full "requests.cpu=$(used requests.cpu) limits.cpu=$(used limits.cpu) pods=$(used pods)"

step "5. Counting objects"
n create service clusterip one --tcp=80:80 >/dev/null; n create service clusterip two --tcp=80:80 >/dev/null
R=$(try n create service clusterip three --tcp=80:80); rec third_service "$(echo "$R" | grep -o 'exceeded quota: compute, requested: services=1, used: services=2, limited: services=2' | head -1)"

step "6. Lowering a quota below current use"
n patch resourcequota compute --type merge -p '{"spec":{"hard":{"pods":"2"}}}' >/dev/null; sleep 3
rec pods_running_after_lowering "$(n get pods --field-selector=status.phase=Running --no-headers | wc -l)"
rec quota_pods_used_hard "$(used pods)/$(n get resourcequota compute -o jsonpath='{.status.hard.pods}')"
n scale deploy app --replicas=2 >/dev/null; sleep 5
rec pods_after_scale_down "$(n get pods --no-headers | wc -l)"
R=$(try n run extra --image=alpine:latest --restart=Never -- sleep 60); rec extra_pod "$(echo "$R" | grep -o 'exceeded quota: compute, requested: pods=1, used: pods=3, limited: pods=2' | head -1)"

step "7. A quota scoped to a PriorityClass"
k create namespace team-b >/dev/null
for _ in $(seq 30); do k -n team-b get sa default >/dev/null 2>&1 && break; sleep 1; done
k apply -f "$K8S/priority.yaml" >/dev/null
# a brand-new quota can take a moment to reach the admission plugin: wait until a server-side dry run is refused
T0=$(date +%s); for _ in $(seq 60); do k apply --dry-run=server -f "$K8S/vip-pod.yaml" >/dev/null 2>&1 || break; sleep 1; done
rec quota_enforced_within_60s "$( [ $(( $(date +%s) - T0 )) -lt 60 ] && echo yes || echo no)"
R=$(k apply -f "$K8S/vip-pod.yaml" 2>&1 || true); echo "$R" | cat > "$W/priority.txt"
rec vip_pod "$(echo "$R" | grep -o 'exceeded quota: no-high-priority, requested: pods=1, used: pods=0, limited: pods=0' | head -1)"
rec priority_class_created "$(k get priorityclass high -o jsonpath='{.value}')"
rec normal_pod_in_team_b "$(try k -n team-b run normal --image=alpine:latest --restart=Never -- sleep 60)"

echo; echo "results in $OUT"
