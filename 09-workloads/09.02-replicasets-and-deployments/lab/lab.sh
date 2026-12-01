#!/usr/bin/env bash
# Lesson 09.02 lab: ReplicaSets and Deployments. Desired state, self-healing, label adoption,
# templates, scaling and which pods go first, a Deployment's authority over its ReplicaSet,
# and cascading vs orphan deletion. Creates the kind cluster "rs" (3 nodes). No ports published.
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
live() { k get pods -l "$1" -o json | jq -r '[.items[] | select(.metadata.deletionTimestamp==null)] | .[].metadata.name' | sort; }
nlive() { live "$1" | grep -c . || true; }
waitn() { for _ in $(seq 240); do [ "$(nlive "$1")" = "$2" ] && [ "$(k get pods -l "$1" --field-selector=status.phase=Running -o json | jq '[.items[] | select(.metadata.deletionTimestamp==null)] | length')" = "$2" ] && return 0; sleep 0.25; done; return 1; }

for img in nginx:alpine "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
kd create cluster --name rs --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >/dev/null 2>&1
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine --name rs >>"$W/kind-load.log" 2>&1 && break; sleep 2; done

step "1. A ReplicaSet keeps a number of pods running"
k apply -f "$K8S/replicaset.yaml" >/dev/null; waitn app=rs-demo 3
rec rs_pods "$(nlive app=rs-demo)"
rec rs_pod_owner "$(k get pods -l app=rs-demo -o jsonpath='{.items[0].metadata.ownerReferences[0].kind}/{.items[0].metadata.ownerReferences[0].name}')"
rec rs_pod_name_prefix "$(live app=rs-demo | head -1 | grep -c '^rs-demo-[a-z0-9]\{5\}$')"
s=$(now); k delete pod $(live app=rs-demo | head -2) --wait=false >/dev/null; waitn app=rs-demo 3; e=$(now)
rec two_deleted_replaced_s "$(secs "$s" "$e")"

step "2. Label adoption: a stray pod with the same label"
k apply -f "$K8S/stray-pod.yaml" >/dev/null; sleep 4
rec pods_after_stray "$(nlive app=rs-demo)"
rec stray_survived "$(k get pod stray -o jsonpath='{.metadata.deletionTimestamp}' 2>/dev/null | grep -q . && echo deleted || (k get pod stray >/dev/null 2>&1 && echo kept || echo deleted))"
k delete pod stray --ignore-not-found --wait=false >/dev/null 2>&1 || true
waitn app=rs-demo 3 || true

step "3. A ReplicaSet doesn't update existing pods"
BEFORE=$(live app=rs-demo)
k patch rs rs-demo --type=json -p '[{"op":"replace","path":"/spec/template/spec/containers/0/env/0/value","value":"green"}]' >/dev/null
sleep 3
rec existing_pods_color "$(for p in $BEFORE; do k exec "$p" -- printenv COLOR; done | sort -u | paste -sd, -)"
OLD=$(echo "$BEFORE" | head -1); k delete pod "$OLD" --wait=false >/dev/null; waitn app=rs-demo 3
NEW=$(comm -13 <(echo "$BEFORE") <(live app=rs-demo) | head -1)
rec replacement_pod_color "$(k exec "$NEW" -- printenv COLOR)"
k delete rs rs-demo >/dev/null

step "4. A Deployment manages ReplicaSets"
k apply -f "$K8S/deployment.yaml" >/dev/null; k rollout status deploy/web --timeout=120s >/dev/null
RS=$(k get rs -l app=web -o jsonpath='{.items[0].metadata.name}')
HASH=$(k get rs "$RS" -o jsonpath='{.metadata.labels.pod-template-hash}')
rec rs_name_is_deploy_plus_hash "$( [ "$RS" = "web-$HASH" ] && echo yes || echo no)"
rec pod_has_hash_label "$(k get pods -l app=web,pod-template-hash=$HASH --no-headers | wc -l)"
rec ownership_chain "$(k get pods -l app=web -o jsonpath='{.items[0].metadata.ownerReferences[0].kind}') -> $(k get rs "$RS" -o jsonpath='{.metadata.ownerReferences[0].kind}')"
rec deploy_conditions "$(k get deploy web -o json | jq -r '[.status.conditions[] | "\(.type)=\(.status)"] | sort | join(",")')"
rec spread_over_nodes "$(k get pods -l app=web -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | sort -u | wc -l)"

step "5. Scaling, and which pods go first"
ORIG=$(live app=web)
s=$(now); k scale deploy/web --replicas=6 >/dev/null; k rollout status deploy/web --timeout=120s >/dev/null; e=$(now)
rec scale_to_6_s "$(secs "$s" "$e")"
rec ready_at_6 "$(k get deploy web -o jsonpath='{.status.readyReplicas}')"
k scale deploy/web --replicas=3 >/dev/null; waitn app=web 3
rec originals_survived_scale_down "$(comm -12 <(echo "$ORIG") <(live app=web) | wc -l)"
CHEAP=$(live app=web | head -1)
k annotate pod "$CHEAP" controller.kubernetes.io/pod-deletion-cost=-100 >/dev/null
k scale deploy/web --replicas=2 >/dev/null; waitn app=web 2
rec deletion_cost_pod_removed "$(live app=web | grep -qx "$CHEAP" && echo no || echo yes)"
k scale deploy/web --replicas=3 >/dev/null; waitn app=web 3

step "6. The Deployment is in charge of its ReplicaSet"
RS=$(k get rs -l app=web -o jsonpath='{.items[0].metadata.name}')
k scale rs "$RS" --replicas=5 >/dev/null
sleep 5
rec rs_replicas_after_manual_scale "$(k get rs "$RS" -o jsonpath='{.spec.replicas}')"
rec pods_after_manual_scale "$(nlive app=web)"
s=$(now); k delete rs "$RS" --wait=false >/dev/null
for _ in $(seq 240); do NEWRS=$(k get rs -l app=web -o json | jq -r '[.items[] | select(.metadata.deletionTimestamp==null)][0].metadata.name // empty'); [ -n "$NEWRS" ] && break; sleep 0.25; done
k rollout status deploy/web --timeout=120s >/dev/null; e=$(now)
rec rs_recreated_same_name "$( [ "$NEWRS" = "$RS" ] && echo yes || echo no)"
rec deleted_rs_recovered_s "$(secs "$s" "$e")"
rec ready_after_rs_delete "$(k get deploy web -o jsonpath='{.status.readyReplicas}')"

step "7. Deleting: cascade vs orphan"
k delete deploy web --cascade=orphan >/dev/null
sleep 2
rec after_orphan_delete "deploy=$(k get deploy web --no-headers 2>/dev/null | wc -l) rs=$(k get rs -l app=web --no-headers | wc -l) pods=$(nlive app=web)"
rec orphaned_rs_owner "$(k get rs -l app=web -o jsonpath='{.items[0].metadata.ownerReferences[0].kind}' | grep . || echo none)"
k apply -f "$K8S/deployment.yaml" >/dev/null; sleep 3
rec readopted_rs_owner "$(k get rs -l app=web -o jsonpath='{.items[0].metadata.ownerReferences[0].kind}')"
rec readopted_rs_count "$(k get rs -l app=web --no-headers | wc -l)"
k delete deploy web >/dev/null
for _ in $(seq 120); do [ "$(nlive app=web)" = 0 ] && break; sleep 0.5; done
rec after_cascade_delete "deploy=$(k get deploy web --no-headers 2>/dev/null | wc -l) rs=$(k get rs -l app=web --no-headers 2>/dev/null | wc -l) pods=$(nlive app=web)"

echo
echo "Results saved to $OUT. Run ./verify.sh next. The cluster is still running:"
echo "   export KUBECONFIG=$KUBECONFIG; kubectl get all"
echo "Run ./cleanup.sh to delete it."
