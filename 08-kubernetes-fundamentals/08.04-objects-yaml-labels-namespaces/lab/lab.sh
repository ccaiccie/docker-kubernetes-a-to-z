#!/usr/bin/env bash
# Lesson 08.04 lab: objects, spec vs status, YAML structure, labels and selectors, annotations
# and namespaces. Creates the kind cluster "obj" with its own kubeconfig in work/. No ports published.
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
n() { k get pods --no-headers "$@" 2>/dev/null | wc -l; }
eps() { k get endpointslices -l kubernetes.io/service-name="$1" -o json | jq '[.items[].endpoints[]?] | length'; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
kd create cluster --name obj --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >/dev/null 2>&1
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name obj >>"$W/kind-load.log" 2>&1 && break; sleep 2; done

step "1. The anatomy of an object"
k apply -f "$K8S/deployment.yaml" >/dev/null; k rollout status deploy/obj-web --timeout=120s >/dev/null
k get deploy obj-web -o json > "$W/live.json"
rec written_top_level "$(grep -E '^[a-zA-Z]+:' "$K8S/deployment.yaml" | cut -d: -f1 | paste -sd, -)"
rec live_top_level "$(jq -r 'keys_unsorted | join(",")' "$W/live.json")"
rec server_added_metadata "$(jq -r '.metadata | [has("uid"), has("resourceVersion"), has("generation"), has("creationTimestamp"), has("managedFields")] | map(tostring) | join(",")' "$W/live.json")"
rec uid_format "$(jq -r '.metadata.uid' "$W/live.json" | grep -c -E '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')"
rec defaults_filled "$(jq -r '[.spec.strategy.type, (.spec.revisionHistoryLimit|tostring), (.spec.progressDeadlineSeconds|tostring), .spec.template.spec.restartPolicy, .spec.template.spec.dnsPolicy] | join(",")' "$W/live.json")"
rec written_lines "$(grep -c . "$K8S/deployment.yaml")"
rec live_yaml_lines "$(k get deploy obj-web -o yaml | wc -l)"

step "2. spec is what you want; status is what is"
rec spec_vs_status "$(jq -r '"spec.replicas=\(.spec.replicas) status.readyReplicas=\(.status.readyReplicas) status.availableReplicas=\(.status.availableReplicas)"' "$W/live.json")"
rec generation_before "$(jq -r '"\(.metadata.generation)/\(.status.observedGeneration)"' "$W/live.json")"
RV1=$(jq -r .metadata.resourceVersion "$W/live.json")
k scale deploy/obj-web --replicas=5 >/dev/null; k rollout status deploy/obj-web --timeout=120s >/dev/null
rec generation_after_scale "$(k get deploy obj-web -o jsonpath='{.metadata.generation}/{.status.observedGeneration}')"
rec resource_version_changed "$( [ "$(k get deploy obj-web -o jsonpath='{.metadata.resourceVersion}')" != "$RV1" ] && echo yes || echo no)"
k annotate deploy obj-web course.example/note="annotations are for people and tools" >/dev/null
k scale deploy/obj-web --replicas=3 >/dev/null; k rollout status deploy/obj-web --timeout=120s >/dev/null

step "3. The API server checks what you send"
rec missing_apiversion "$(k apply -f "$K8S/bad-noversion.yaml" 2>&1 | grep -o -m1 'apiVersion not set' || true)"
rec typo_field "$(k apply -f "$K8S/bad-typo.yaml" 2>&1 | grep -o -m1 'unknown field "spec.replica"' || true)"
rec typo_created "$(k get deploy obj-typo >/dev/null 2>&1 && echo yes || echo no)"
rec typo_with_validate_ignore "$(k apply -f "$K8S/bad-typo.yaml" --validate=ignore >/dev/null 2>&1 && k get deploy obj-typo -o jsonpath='{.spec.replicas}')"
k delete deploy obj-typo --ignore-not-found >/dev/null

step "4. Labels and selectors"
k apply -f "$K8S/shop-pods.yaml" >/dev/null; k wait --for=condition=Ready pod -l app=shop --timeout=120s >/dev/null
rec all_shop "$(n -l app=shop)"
rec eq_tier_web "$(n -l tier=web)"
rec eq_and "$(n -l app=shop,env=prod)"
rec not_equal "$(n -l 'app=shop,tier!=db')"
rec set_in "$(n -l 'tier in (web,api)')"
rec set_notin "$(n -l 'app=shop,env notin (prod)')"
rec has_key "$(n -l env)"
rec missing_key "$(k get pods -l 'app=shop,!env' -o jsonpath='{.items[*].metadata.name}')"
rec label_columns "$(k get pods -l tier=web -L tier,env --no-headers | awk '{print $1":"$(NF-1)":"$NF}' | sort | paste -sd, -)"

step "5. Selectors drive Services and controllers"
k apply -f "$K8S/shop-service.yaml" >/dev/null; sleep 3
rec service_endpoints "$(eps shop-web)"
k label pod shop-web-dev tier=frontend --overwrite >/dev/null; sleep 3
rec endpoints_after_relabel "$(eps shop-web)"
k label pod shop-web-dev tier=web --overwrite >/dev/null; sleep 3
rec endpoints_after_restore "$(eps shop-web)"
VICTIM=$(k get pods -l app=obj-web -o jsonpath='{.items[0].metadata.name}')
k label pod "$VICTIM" app=quarantine --overwrite >/dev/null
for _ in $(seq 60); do [ "$(k get pods -l app=obj-web --field-selector=status.phase=Running --no-headers | wc -l)" = 3 ] && break; sleep 0.5; done
rec deployment_pods_after_relabel "$(n -l app=obj-web --field-selector=status.phase=Running)"
rec quarantined_pod_still_running "$(k get pod "$VICTIM" -o jsonpath='{.status.phase}')"
rec quarantined_owner "$(k get pod "$VICTIM" -o jsonpath='{.metadata.ownerReferences[0].kind}' | grep . || echo none)"
rec normal_pod_owner "$(k get pods -l app=obj-web -o jsonpath='{.items[0].metadata.ownerReferences[0].kind}')"
k delete pod "$VICTIM" --wait=false >/dev/null

step "6. Annotations: metadata you can't select on"
rec annotations "$(k get deploy obj-web -o json | jq -r '.metadata.annotations | keys | map(select(startswith("course.example") or startswith("kubectl.kubernetes.io") or startswith("deployment.kubernetes.io"))) | join(",")')"
rec select_by_annotation "$(k get deploy -l course.example/owner 2>&1 | grep -c obj-web || true)"

step "7. Namespaces"
rec default_namespaces "$(k get ns -o name | sed 's#namespace/##' | sort | paste -sd, -)"
k create namespace obj-dev >/dev/null; k create namespace obj-prod >/dev/null
k apply -n obj-dev -f "$K8S/namespaced.yaml" >/dev/null; k apply -n obj-prod -f "$K8S/namespaced.yaml" >/dev/null
k -n obj-dev rollout status deploy/web --timeout=120s >/dev/null; k -n obj-prod rollout status deploy/web --timeout=120s >/dev/null
rec same_name_two_namespaces "$(k get deploy -A --field-selector metadata.name=web -o jsonpath='{range .items[*]}{.metadata.namespace}{"\n"}{end}' | sort | paste -sd, -)"
rec default_ns_sees "$(k get deploy -o name | sort | paste -sd, -)"
k config set-context --current --namespace=obj-dev >/dev/null
rec context_namespace "$(k config view --minify -o jsonpath='{..namespace}')"
rec now_default_sees "$(k get deploy -o name | paste -sd, -)"
k config set-context --current --namespace=default >/dev/null
k -n obj-dev run probe --image=alpine:latest --image-pull-policy=IfNotPresent --restart=Never --command -- sleep 600 >/dev/null
k -n obj-dev wait --for=condition=Ready pod/probe --timeout=60s >/dev/null
DEV_IP=$(k -n obj-dev get svc web -o jsonpath='{.spec.clusterIP}'); PROD_IP=$(k -n obj-prod get svc web -o jsonpath='{.spec.clusterIP}')
rec dns_short_name_is_own_ns "$( [ "$(k -n obj-dev exec probe -- getent hosts web | awk '{print $1}')" = "$DEV_IP" ] && echo yes || echo no)"
rec dns_other_ns_name "$( [ "$(k -n obj-dev exec probe -- getent hosts web.obj-prod | awk '{print $1}')" = "$PROD_IP" ] && echo yes || echo no)"
rec dns_fqdn "$( [ "$(k -n obj-dev exec probe -- getent hosts web.obj-prod.svc.cluster.local | awk '{print $1}')" = "$PROD_IP" ] && echo yes || echo no)"
# Only the cluster's own search domains (the host may add its own, which we don't record).
rec search_domains "$(k -n obj-dev exec probe -- cat /etc/resolv.conf | awk '/^search/{for(i=2;i<=NF;i++) print $i}' | grep 'cluster\.local$' | paste -sd' ' -)"
rec http_other_namespace "$(k -n obj-dev exec probe -- wget -q -T 3 -O /dev/null -S http://web.obj-prod 2>&1 | grep -o -m1 'HTTP/1.1 [0-9]*')"
rec cluster_scoped_examples "$(k api-resources --namespaced=false --no-headers | awk '{print $1}' | grep -E '^(nodes|namespaces|persistentvolumes|clusterroles|storageclasses)$' | sort | paste -sd, -)"
rec cluster_scoped_count "$(k api-resources --namespaced=false --no-headers | wc -l)"
rec namespaced_count "$(k api-resources --namespaced=true --no-headers | wc -l)"
rec objects_in_obj_prod "$(k get all -n obj-prod --no-headers | wc -l)"
s=$(now); k delete namespace obj-prod >/dev/null; e=$(now)
rec delete_namespace_s "$(secs "$s" "$e")"
rec obj_prod_after_delete "$(k get all -n obj-prod --no-headers 2>/dev/null | wc -l)"
rec obj_dev_untouched "$(k -n obj-dev get deploy web -o jsonpath='{.status.readyReplicas}')"

echo
echo "Results saved to $OUT. Run ./verify.sh next. The cluster is still running:"
echo "   export KUBECONFIG=$KUBECONFIG; kubectl get all -A"
echo "Run ./cleanup.sh to delete it."
