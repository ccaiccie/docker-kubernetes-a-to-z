#!/usr/bin/env bash
# Lesson 09.03 lab: rolling updates and rollbacks under constant traffic.
# Builds roll-app:v1, v2 and broken (label course.lab=roll); creates the kind cluster "roll" (3 nodes).
# No ports published. Needs: docker, kind, kubectl, jq, bc on PATH.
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
# traffic N FILE: N requests, 10 per second, from the client pod; one version or FAIL per line
traffic() { k exec client -- sh -c "for i in \$(seq $1); do if r=\$(wget -q -T 2 -O- http://roll/ 2>/dev/null); then echo \"\$r\" | cut -d' ' -f2; else echo FAIL; fi; sleep 0.1; done" > "$2"; }
# sample FILE: every 0.3 s record "live-pods available" until stopped
sample() { while true; do
    pods=$(k get pods -l app=roll -o json | jq '[.items[] | select(.metadata.deletionTimestamp==null)] | length')
    avail=$(k get deploy roll -o jsonpath='{.status.availableReplicas}'); echo "$pods ${avail:-0}"; sleep 0.3; done > "$1"; }
summary() { echo "max_pods=$(awk '{print $1}' "$1" | sort -n | tail -1) min_available=$(awk '{print $2}' "$1" | sort -n | head -1)"; }
fails() { grep -c FAIL "$1" || true; }
versions() { grep -v FAIL "$1" | sort | uniq -c | awk '{print $2"="$1}' | paste -sd, -; }
# rollout NAME CHANGE-CAUSE CMD...: run CMD under traffic and sampling, record the outcome
rollout() { local name=$1 cause=$2; shift 2
  traffic 200 "$W/t-$name.txt" & local T=$!
  sample "$W/s-$name.txt" & local P=$!
  sleep 1.5; local s; s=$(now)
  "$@" >/dev/null; k annotate deploy roll kubernetes.io/change-cause="$cause" --overwrite >/dev/null
  k rollout status deploy/roll --timeout=120s >/dev/null; local e; e=$(now)
  wait $T || true; kill $P 2>/dev/null; wait $P 2>/dev/null || true
  rec "${name}_s" "$(secs "$s" "$e")"
  rec "${name}_traffic" "requests=$(grep -c . "$W/t-$name.txt") failed=$(fails "$W/t-$name.txt") $(versions "$W/t-$name.txt")"
  rec "${name}_bounds" "$(summary "$W/s-$name.txt")"; }
strategy() { k patch deploy roll --type=merge -p "{\"spec\":{\"strategy\":{\"type\":\"RollingUpdate\",\"rollingUpdate\":{\"maxSurge\":$1,\"maxUnavailable\":$2}}}}" >/dev/null; }
bump() { k patch deploy roll --type=merge -p "{\"spec\":{\"template\":{\"metadata\":{\"annotations\":{\"lab/rollout\":\"$1\"}}}}}"; }

for img in golang:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
for v in v1 v2 broken; do dk build -q --label course.lab=roll --build-arg VERSION=$v -t roll-app:$v "$LAB/app" >/dev/null; done
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
kd create cluster --name roll --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >/dev/null 2>&1
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image roll-app:v1 roll-app:v2 roll-app:broken alpine:latest --name roll >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
k apply -f "$K8S/app.yaml" >/dev/null; k rollout status deploy/roll --timeout=120s >/dev/null; k wait --for=condition=Ready pod/client --timeout=60s >/dev/null

step "1. The default rolling update: maxSurge 25%, maxUnavailable 25% (4 replicas)"
RS1=$(k get rs -l app=roll -o jsonpath='{.items[0].metadata.name}')
rollout default "v2: new feature" k set image deploy/roll app=roll-app:v2
rec rs_after_first_update "$(k get rs -l app=roll -o jsonpath='{range .items[*]}{.spec.replicas}{" "}{end}' | tr ' ' '\n' | grep -c . ) replicasets, old one at $(k get rs "$RS1" -o jsonpath='{.spec.replicas}')"

step "2. Surge first: maxSurge 1, maxUnavailable 0"
strategy 1 0; rollout surge "v2: surge-only restart" bump surge

step "3. Unavailable first: maxSurge 0, maxUnavailable 1"
strategy 0 1; rollout unavail "v2: unavailable-only restart" bump unavail
strategy 1 0

step "4. Rollout history"
rec history_revisions "$(k rollout history deploy/roll | awk 'NR>2 && NF' | wc -l)"
rec history_causes "$(k rollout history deploy/roll | awk 'NR>2 && NF {$1=""; print substr($0,2)}' | paste -sd'|' -)"

step "5. A broken release stalls; the old pods keep serving"
traffic 450 "$W/t-broken.txt" & T=$!
s=$(now); k set image deploy/roll app=roll-app:broken >/dev/null
k annotate deploy roll kubernetes.io/change-cause="broken: readiness never passes" --overwrite >/dev/null
set +e; k rollout status deploy/roll --timeout=120s > "$W/broken-status.txt" 2>&1; RC=$?; set -e; e=$(now)
rec broken_rollout_status_exit "$RC"
rec broken_rollout_message "$(grep -o -m1 'exceeded its progress deadline' "$W/broken-status.txt" || true)"
rec broken_detected_after_s "$(secs "$s" "$e")"
rec broken_condition "$(k get deploy roll -o json | jq -r '.status.conditions[] | select(.type=="Progressing") | "\(.status)/\(.reason)"')"
rec broken_pods "$(k get pods -l app=roll --no-headers | awk '{print $2}' | sort | uniq -c | awk '{print $2"x"$1}' | paste -sd, -)"
wait $T || true
rec broken_traffic "requests=$(grep -c . "$W/t-broken.txt") failed=$(fails "$W/t-broken.txt") $(versions "$W/t-broken.txt")"

step "6. Roll back"
rollout undo "rollback to the last good revision" k rollout undo deploy/roll
rec after_undo_image "$(k get deploy roll -o jsonpath='{.spec.template.spec.containers[0].image}')"
rec after_undo_revision "$(k get deploy roll -o jsonpath='{.metadata.annotations.deployment\.kubernetes\.io/revision}')"
rollout undo1 "rollback to revision 1" k rollout undo deploy/roll --to-revision=1
rec after_undo1_image "$(k get deploy roll -o jsonpath='{.spec.template.spec.containers[0].image}')"
rec rs_count_after_rollbacks "$(k get rs -l app=roll --no-headers | wc -l)"

step "7. Pause, make two changes, resume: one rollout"
RSN=$(k get rs -l app=roll --no-headers | wc -l)
k rollout pause deploy/roll >/dev/null
k set image deploy/roll app=roll-app:v2 >/dev/null; k set env deploy/roll GREETING=hello >/dev/null
sleep 4
rec paused_new_rs "$(( $(k get rs -l app=roll --no-headers | wc -l) - RSN ))"
rec paused_pods_image "$(k get pods -l app=roll -o jsonpath='{range .items[*]}{.spec.containers[0].image}{"\n"}{end}' | sort -u | paste -sd, -)"
k rollout resume deploy/roll >/dev/null; k rollout status deploy/roll --timeout=120s >/dev/null
rec resumed_new_rs "$(( $(k get rs -l app=roll --no-headers | wc -l) - RSN ))"
rec resumed_pods "$(k get pods -l app=roll -o json | jq -r '[.items[] | select(.metadata.deletionTimestamp==null) | "\(.spec.containers[0].image) GREETING=\(.spec.containers[0].env[0].value)"] | unique | join(",")')"

step "8. The Recreate strategy"
k patch deploy roll --type=merge -p '{"spec":{"strategy":{"type":"Recreate","rollingUpdate":null}}}' >/dev/null
rollout recreate "Recreate strategy" k set image deploy/roll app=roll-app:v1

echo
echo "Results saved to $OUT. Run ./verify.sh next. The cluster is still running:"
echo "   export KUBECONFIG=$KUBECONFIG; kubectl rollout history deploy/roll"
echo "Run ./cleanup.sh to delete it."
