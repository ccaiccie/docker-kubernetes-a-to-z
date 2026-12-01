#!/usr/bin/env bash
# Lesson 09.04 lab: DaemonSets, Jobs and CronJobs.
# Creates the kind cluster "batch" (3 nodes) with its own kubeconfig in work/. No ports published.
# Needs: docker, kind, kubectl, jq, bc on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq bc; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
now() { date +%s.%N; }
secs() { printf '%.1f' "$(echo "$2 - $1" | bc)"; }
dsn() { k get ds "$1" -o jsonpath='{.status.desiredNumberScheduled}/{.status.numberReady}'; }
nodes_of() { k get pods -l app="$1" -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | sort | paste -sd, -; }

for img in alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
kd create cluster --name batch --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >/dev/null 2>&1
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image alpine:latest --name batch >>"$W/kind-load.log" 2>&1 && break; sleep 2; done

step "1. DaemonSets: one pod per node"
k apply -f "$K8S/daemonsets.yaml" >/dev/null
k rollout status ds/node-agent --timeout=120s >/dev/null; k rollout status ds/node-agent-all --timeout=120s >/dev/null
rec ds_default "$(dsn node-agent) on $(nodes_of node-agent)"
rec ds_tolerating "$(dsn node-agent-all) on $(nodes_of node-agent-all)"
rec control_plane_taint "$(k get node batch-control-plane -o jsonpath='{.spec.taints[0].key}:{.spec.taints[0].effect}')"
rec agent_log "$(k logs "$(k get pods -l app=node-agent -o jsonpath='{.items[0].metadata.name}')" | head -1 | sed 's/batch-worker[0-9]*/batch-worker…/')"
rec ds_ssd_before "$(dsn ssd-agent)"
s=$(now); k label node batch-worker2 disk=ssd >/dev/null
for _ in $(seq 120); do [ "$(dsn ssd-agent)" = "1/1" ] && break; sleep 0.25; done; e=$(now)
rec ds_ssd_after_label "$(dsn ssd-agent) on $(nodes_of ssd-agent)"
rec ds_ssd_pod_after_s "$(secs "$s" "$e")"
k label node batch-worker2 disk- >/dev/null
for _ in $(seq 120); do [ "$(k get pods -l app=ssd-agent --no-headers 2>/dev/null | wc -l)" = 0 ] && break; sleep 0.5; done
rec ds_ssd_after_unlabel "$(dsn ssd-agent) pods=$(k get pods -l app=ssd-agent --no-headers 2>/dev/null | wc -l)"
k delete pod -l app=node-agent --wait=false >/dev/null; sleep 1
k rollout status ds/node-agent --timeout=120s >/dev/null
rec ds_self_heals "$(dsn node-agent)"
rec ds_update_strategy "$(k get ds node-agent -o jsonpath='{.spec.updateStrategy.type} maxUnavailable={.spec.updateStrategy.rollingUpdate.maxUnavailable}')"

step "2. Jobs: run to completion"
k apply -f "$K8S/jobs.yaml" >/dev/null
maxp=0; s=$(now)
for _ in $(seq 240); do
  a=$(k get pods -l job-name=batch-parallel --field-selector=status.phase=Running --no-headers 2>/dev/null | wc -l); [ "$a" -gt "$maxp" ] && maxp=$a
  [ "$(k get job batch-parallel -o jsonpath='{.status.succeeded}')" = 5 ] && break; sleep 0.25; done; e=$(now)
rec parallel_succeeded "$(k get job batch-parallel -o jsonpath='{.status.succeeded}')"
rec parallel_max_running "$maxp"
rec parallel_pods "$(k get pods -l job-name=batch-parallel --no-headers | wc -l)"
rec parallel_s "$(secs "$s" "$e")"
k wait --for=condition=Failed job/batch-fails --timeout=180s >/dev/null
rec fails_condition "$(k get job batch-fails -o json | jq -r '.status.conditions[] | select(.type=="Failed") | "\(.type)/\(.reason)"')"
rec fails_pods "$(k get pods -l job-name=batch-fails --no-headers | wc -l)"
rec fails_log "$(k logs "$(k get pods -l job-name=batch-fails -o jsonpath='{.items[0].metadata.name}')" | head -1)"
k wait --for=condition=Failed job/batch-slow --timeout=120s >/dev/null
rec slow_condition "$(k get job batch-slow -o json | jq -r '.status.conditions[] | select(.type=="Failed") | "\(.type)/\(.reason)"')"
rec slow_pods_left "$(k get pods -l job-name=batch-slow --field-selector=status.phase=Running --no-headers | wc -l)"
k wait --for=condition=Complete job/batch-indexed --timeout=120s >/dev/null
rec indexed_outputs "$(for p in $(k get pods -l job-name=batch-indexed -o name); do k logs "$p"; done | sort | paste -sd'|' -)"
rec indexed_completed "$(k get job batch-indexed -o jsonpath='{.status.completedIndexes}')"
for _ in $(seq 120); do k get job batch-ttl >/dev/null 2>&1 || break; sleep 0.5; done
rec ttl_job_gone "$(k get job batch-ttl >/dev/null 2>&1 && echo still-there || echo deleted)"
rec ttl_pods_gone "$(k get pods -l job-name=batch-ttl --no-headers 2>/dev/null | wc -l)"

step "3. CronJobs"
k apply -f "$K8S/cronjob.yaml" >/dev/null
k create job report-now --from=cronjob/report >/dev/null
k wait --for=condition=Complete job/report-now --timeout=60s >/dev/null
rec manual_run_log "$(k logs job/report-now | sed 's/at [0-9:]*$/at <time>/')"
rec manual_run_owner "$(k get job report-now -o jsonpath='{.metadata.annotations.cronjob\.kubernetes\.io/instantiate}')"
s=$(now)
for _ in $(seq 300); do [ -n "$(k get cronjob report -o jsonpath='{.status.lastScheduleTime}')" ] && break; sleep 0.5; done; e=$(now)
rec scheduled_within_s_le_75 "$( [ "$(echo "$(secs "$s" "$e") <= 75" | bc)" = 1 ] && echo yes || echo no)"
rec last_schedule_second "$(k get cronjob report -o jsonpath='{.status.lastScheduleTime}' | cut -c18-19)"
SJ=$(k get jobs -o json | jq -r '[.items[] | select(.metadata.ownerReferences[0].kind=="CronJob")][0].metadata.name')
k wait --for=condition=Complete "job/$SJ" --timeout=60s >/dev/null
rec scheduled_job_name "$(echo "$SJ" | sed 's/[0-9]*$/<minutes>/')"
rec scheduled_job_owner "$(k get job "$SJ" -o jsonpath='{.metadata.ownerReferences[0].kind}/{.metadata.ownerReferences[0].name}')"
k patch cronjob report -p '{"spec":{"suspend":true}}' >/dev/null
N=$(k get jobs -o json | jq '[.items[] | select(.metadata.ownerReferences[0].kind=="CronJob")] | length')
sleep 65
rec suspended_new_jobs "$(( $(k get jobs -o json | jq '[.items[] | select(.metadata.ownerReferences[0].kind=="CronJob")] | length') - N ))"
rec cron_fields "$(k get cronjob report -o jsonpath='schedule={.spec.schedule} concurrency={.spec.concurrencyPolicy} keep={.spec.successfulJobsHistoryLimit}/{.spec.failedJobsHistoryLimit}')"

echo
echo "Results saved to $OUT. Run ./verify.sh next. The cluster is still running:"
echo "   export KUBECONFIG=$KUBECONFIG; kubectl get ds,jobs,cronjobs,pods -o wide"
echo "Run ./cleanup.sh to delete it."
