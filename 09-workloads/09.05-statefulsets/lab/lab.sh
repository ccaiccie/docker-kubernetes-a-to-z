#!/usr/bin/env bash
# Lesson 09.05 lab: StatefulSets. Ordered start-up, stable names and DNS, a volume per replica,
# what survives a pod deletion and a scale-down, partitioned updates, Parallel management,
# and the PVC retention policy. Creates the kind cluster "sts" (3 nodes). No ports published.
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
ts() { date -d "$1" +%s; }
page() { k exec client -- wget -q -T 3 -O- "http://$1.web/" | sed 's/first-boot=[0-9T:-]*/first-boot=<t>/'; }
fb() { k exec client -- wget -q -T 3 -O- "http://$1.web/" | grep -o 'first-boot=[0-9T:-]*'; }
ready_n() { k get sts "$1" -o jsonpath='{.status.readyReplicas}'; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
kd create cluster --name sts --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >/dev/null 2>&1
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name sts >>"$W/kind-load.log" 2>&1 && break; sleep 2; done

step "1. Ordered start-up and stable names"
k apply -f "$K8S/statefulset.yaml" >/dev/null
k rollout status sts/web --timeout=240s >/dev/null; k wait --for=condition=Ready pod/client --timeout=60s >/dev/null
rec pod_names "$(k get pods -l app=web -o jsonpath='{.items[*].metadata.name}' | tr ' ' '\n' | sort | paste -sd, -)"
C0=$(ts "$(k get pod web-0 -o jsonpath='{.metadata.creationTimestamp}')"); C1=$(ts "$(k get pod web-1 -o jsonpath='{.metadata.creationTimestamp}')"); C2=$(ts "$(k get pod web-2 -o jsonpath='{.metadata.creationTimestamp}')")
R0=$(ts "$(k get pod web-0 -o jsonpath='{.status.conditions[?(@.type=="Ready")].lastTransitionTime}')"); R1=$(ts "$(k get pod web-1 -o jsonpath='{.status.conditions[?(@.type=="Ready")].lastTransitionTime}')")
rec web1_created_after_web0_ready "$( [ "$C1" -ge "$R0" ] && echo yes || echo no)"
rec web2_created_after_web1_ready "$( [ "$C2" -ge "$R1" ] && echo yes || echo no)"
rec startup_order "$(k get pods -l app=web -o json | jq -r '[.items[] | {n:.metadata.name, t:.metadata.creationTimestamp}] | sort_by(.t) | map(.n) | join(",")')"
rec pvcs "$(k get pvc -o jsonpath='{range .items[*]}{.metadata.name}={.status.phase}{"\n"}{end}' | grep '^data-web' | sort | paste -sd, -)"
rec storage_class "$(k get pvc data-web-0 -o jsonpath='{.spec.storageClassName}')"
rec headless_cluster_ip "$(k get svc web -o jsonpath='{.spec.clusterIP}')"
rec dns_per_pod "$(for i in 0 1 2; do [ "$(k exec client -- getent hosts web-$i.web.default.svc.cluster.local | awk '{print $1}')" = "$(k get pod web-$i -o jsonpath='{.status.podIP}')" ] && echo ok; done | grep -c ok)"
rec dns_service_returns_all "$(k exec client -- nslookup web.default.svc.cluster.local 2>/dev/null | grep -c '^Address: 10\.')"
rec page_web1 "$(page web-1)"

step "2. Delete a pod: same name, same volume, new IP"
FB1=$(fb web-1); IP1=$(k get pod web-1 -o jsonpath='{.status.podIP}'); UID1=$(k get pod web-1 -o jsonpath='{.metadata.uid}')
k delete pod web-1 >/dev/null
for _ in $(seq 240); do [ "$(k get pod web-1 -o jsonpath='{.metadata.uid}' 2>/dev/null)" != "$UID1" ] && [ "$(k get pod web-1 -o jsonpath='{.status.containerStatuses[0].ready}' 2>/dev/null)" = true ] && break; sleep 0.25; done
rec recreated_name "$(k get pod web-1 -o jsonpath='{.metadata.name}')"
rec same_pvc "$(k get pod web-1 -o jsonpath='{.spec.volumes[?(@.name=="data")].persistentVolumeClaim.claimName}')"
rec same_first_boot "$( [ "$(fb web-1)" = "$FB1" ] && echo yes || echo no)"
rec page_after_delete "$(page web-1)"
rec ip_changed "$( [ "$(k get pod web-1 -o jsonpath='{.status.podIP}')" != "$IP1" ] && echo yes || echo no)"
rec dns_follows_new_ip "$( [ "$(k exec client -- getent hosts web-1.web.default.svc.cluster.local | awk '{print $1}')" = "$(k get pod web-1 -o jsonpath='{.status.podIP}')" ] && echo yes || echo no)"

step "3. Scale down and up: highest ordinal first, volumes kept"
FB2=$(fb web-2)
k scale sts web --replicas=1 >/dev/null
gone_pass() { for p in web-2 web-1; do k get pod $p >/dev/null 2>&1 || { echo "$GONE" | grep -q $p || GONE="$GONE $p"; }; done; }
GONE=""; for _ in $(seq 240); do
  gone_pass
  [ "$(k get pods -l app=web --no-headers 2>/dev/null | wc -l)" = 1 ] && break; sleep 0.25; done
gone_pass   # a pod can vanish between the pass and the count
rec scale_down_order "$(echo $GONE | tr ' ' ',')"
rec pvcs_after_scale_down "$(k get pvc --no-headers | grep -c '^data-web')"
k scale sts web --replicas=3 >/dev/null; k rollout status sts/web --timeout=240s >/dev/null
rec scale_up_reattached "$( [ "$(fb web-2)" = "$FB2" ] && echo yes || echo no)"
rec page_web2_after_scale "$(page web-2)"

step "4. Partitioned rolling update"
k patch sts web -p '{"spec":{"updateStrategy":{"type":"RollingUpdate","rollingUpdate":{"partition":2}}}}' >/dev/null
k set env sts/web VERSION=2 >/dev/null
for _ in $(seq 240); do page web-2 2>/dev/null | grep -q ' v2 ' && break; sleep 0.5; done; sleep 2
rec partition2_versions "$(for i in 0 1 2; do page web-$i | awk '{print $1":"$2}'; done | paste -sd, -)"
k patch sts web -p '{"spec":{"updateStrategy":{"rollingUpdate":{"partition":0}}}}' >/dev/null
ORDER=""; for _ in $(seq 480); do
  for i in 1 0; do echo "$ORDER" | grep -q "web-$i" && continue; page web-$i 2>/dev/null | grep -q ' v2 ' && ORDER="$ORDER web-$i"; done
  [ "$(echo $ORDER | wc -w)" = 2 ] && break; sleep 0.25; done
k rollout status sts/web --timeout=240s >/dev/null
rec partition0_update_order "$(echo $ORDER | tr ' ' ',')"
rec all_versions "$(for i in 0 1 2; do page web-$i | awk '{print $1":"$2}'; done | paste -sd, -)"
rec boots_web0 "$(page web-0 | grep -o 'boots=[0-9]*')"

step "5. podManagementPolicy: Parallel, and PVCs deleted with the StatefulSet"
k apply -f "$K8S/parallel.yaml" >/dev/null; k rollout status sts/fast --timeout=240s >/dev/null
T=$(k get pods -l app=fast -o json | jq -r '[.items[].metadata.creationTimestamp] | map(fromdateiso8601) | (max - min)')
rec parallel_creation_spread_s "$T"
rec parallel_pvcs "$(k get pvc --no-headers | grep -c '^data-fast')"
k delete sts fast >/dev/null
for _ in $(seq 120); do [ "$(k get pvc --no-headers 2>/dev/null | grep -c '^data-fast')" = 0 ] && break; sleep 0.5; done
rec fast_pvcs_after_delete "$(k get pvc --no-headers | grep -c '^data-fast' || true)"
k delete sts web >/dev/null
for _ in $(seq 120); do [ "$(k get pods -l app=web --no-headers 2>/dev/null | wc -l)" = 0 ] && break; sleep 0.5; done
rec web_pvcs_after_delete "$(k get pvc --no-headers | grep -c '^data-web')"
rec web_retention_default "$(k get pvc data-web-0 -o jsonpath='{.status.phase}')"

echo
echo "Results saved to $OUT. Run ./verify.sh next. The cluster is still running:"
echo "   export KUBECONFIG=$KUBECONFIG; kubectl get pvc,pv"
echo "Run ./cleanup.sh to delete it."
