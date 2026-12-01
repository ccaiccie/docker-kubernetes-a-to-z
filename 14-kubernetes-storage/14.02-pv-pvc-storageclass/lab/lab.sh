#!/usr/bin/env bash
# Lesson 14.02 lab: PersistentVolumes, PersistentVolumeClaims, StorageClasses and dynamic provisioning.
# Static PV + claim binding, the default StorageClass and WaitForFirstConsumer, node pinning of local
# volumes, what "capacity" means, expansion, PVC protection, ReadWriteOncePod, and Delete vs Retain.
# Creates the kind cluster "pv" (1 control plane + 2 workers). No ports published.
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
phase() { k get "$1" "$2" -o jsonpath='{.status.phase}' 2>/dev/null; }
wait_phase() { for _ in $(seq "${4:-90}"); do [ "$(phase "$1" "$2")" = "$3" ] && return 0; sleep 1; done; return 1; }
events() { k get events --field-selector involvedObject.name="$1" -o jsonpath='{range .items[*]}{.reason}: {.message}{"\n"}{end}'; }
wait_event() { local E; for _ in $(seq 60); do E=$(events "$1"); echo "$E" | grep -q "$2" && { echo "$E" | grep -o "$2" | head -1; return 0; }; sleep 1; done; echo "no event matching: $2"; }

for img in alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name pv --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name pv >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 3 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 3 ] || { echo "only $(k get nodes --no-headers | wc -l) of 3 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image alpine:latest --name pv >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
k -n local-path-storage rollout status deploy/local-path-provisioner --timeout=120s >/dev/null

step "1. What kind gives you out of the box"
SC=$(k get sc -o json)
rec storageclasses "$(echo "$SC" | jq -r '[.items[].metadata.name] | join(",")')"
rec default_class "$(echo "$SC" | jq -r '.items[] | select(.metadata.annotations["storageclass.kubernetes.io/is-default-class"]=="true") | .metadata.name')"
rec default_provisioner "$(k get sc standard -o jsonpath='{.provisioner}')"
rec default_binding_mode "$(k get sc standard -o jsonpath='{.volumeBindingMode}')"
rec default_reclaim "$(k get sc standard -o jsonpath='{.reclaimPolicy}')"
X=$(k get sc standard -o jsonpath='{.allowVolumeExpansion}'); rec default_expansion "${X:-not set}"
rec provisioner_pod "$(k -n local-path-storage get pods -l app=local-path-provisioner -o jsonpath='{.items[0].status.phase}')"
rec provisioner_base_path "$(k -n local-path-storage get cm local-path-config -o jsonpath='{.data.config\.json}' | jq -r '.nodePathMap[0].paths[0]')"
rec csi_drivers "$(k get csidrivers --no-headers 2>/dev/null | wc -l)"
rec pvs_at_start "$(k get pv --no-headers 2>/dev/null | wc -l)"

step "2. Static provisioning: an admin makes the PV, a user claims it"
dk exec pv-worker mkdir -p /mnt/disks/vol1
k apply -f "$K8S/manual-class.yaml" -f "$K8S/static-pv.yaml" >/dev/null
wait_phase pv static-pv Available 30 || true
rec static_pv_phase_before_claim "$(phase pv static-pv)"
k apply -f "$K8S/static-claim.yaml" -f "$K8S/too-big.yaml" >/dev/null
wait_phase pvc static-claim Bound 60 || true
rec static_claim "$(phase pvc static-claim) to $(k get pvc static-claim -o jsonpath='{.spec.volumeName}')"
rec static_claim_asked_got "$(k get pvc static-claim -o jsonpath='{.spec.resources.requests.storage} {.status.capacity.storage}')"
rec static_pv_claim_ref "$(k get pv static-pv -o jsonpath='{.spec.claimRef.namespace}/{.spec.claimRef.name}')"
rec too_big_phase "$(phase pvc too-big)"
rec too_big_event "$(wait_event too-big 'no volume plugin matched name: kubernetes.io/no-provisioner')"
k apply -f "$K8S/static-user.yaml" >/dev/null; k wait --for=condition=Ready pod/static-user --timeout=120s >/dev/null
rec static_user_node "$(k get pod static-user -o jsonpath='{.spec.nodeName}')"
k exec static-user -- sh -c 'echo static-data > /data/f'
rec static_file_on_node "$(dk exec pv-worker cat /mnt/disks/vol1/f)"

step "3. Dynamic provisioning with the default class"
k apply -f "$K8S/no-class.yaml" >/dev/null; sleep 3
rec omitted_class_becomes "$(k get pvc data -o jsonpath='{.spec.storageClassName}')"
X=$(k get pvc empty-class -o jsonpath='{.spec.storageClassName}'); rec empty_class_stays "${X:-(empty)}"
rec data_phase_no_pod "$(phase pvc data)"
rec data_event_no_pod "$(wait_event data 'waiting for first consumer to be created before binding')"
rec empty_class_event "$(wait_event empty-class 'no persistent volumes available for this claim and no storage class is set')"
rec standard_pvs_before_consumer "$(k get pv -o json | jq '[.items[] | select(.spec.storageClassName=="standard")] | length')"
T0=$(date +%s); k apply -f "$K8S/writer.yaml" >/dev/null
wait_phase pvc data Bound 120 || true; k wait --for=condition=Ready pod/writer --timeout=120s >/dev/null
rec bind_seconds_after_pod "$(( $(date +%s) - T0 ))"
PV=$(k get pvc data -o jsonpath='{.spec.volumeName}')
UIDC=$(k get pvc data -o jsonpath='{.metadata.uid}')
rec pv_named_after_claim_uid "$( [ "$PV" = "pvc-$UIDC" ] && echo yes || echo "no ($PV)")"
rec pv_provisioned_by "$(k get pv "$PV" -o jsonpath='{.metadata.annotations.pv\.kubernetes\.io/provisioned-by}')"
rec pv_reclaim "$(k get pv "$PV" -o jsonpath='{.spec.persistentVolumeReclaimPolicy}')"
rec pv_source "$(k get pv "$PV" -o json | jq -r '.spec | if .hostPath then "hostPath " + (.hostPath.path | sub("pvc-[0-9a-f-]+"; "pvc-UID")) else "other" end')"
rec pv_node_affinity "$(k get pv "$PV" -o jsonpath='{.spec.nodeAffinity.required.nodeSelectorTerms[0].matchExpressions[0].values[0]}')"
rec data_dir_on_node "$(dk exec pv-worker test -d "/var/local-path-provisioner/${PV}_default_data" && echo "${PROV_PATH:-/var/local-path-provisioner}/pvc-UID_default_data" || echo missing)"
rec writer_note "$(dk exec pv-worker cat "/var/local-path-provisioner/${PV}_default_data/note")"

step "4. The volume pins the pod to a node; RWO means one node"
k apply -f "$K8S/reader-other-node.yaml" >/dev/null
rec elsewhere_event "$(wait_event reader-elsewhere "didn't match PersistentVolume's node affinity")"
rec elsewhere_phase "$(phase pod reader-elsewhere)"
k apply -f "$K8S/reader.yaml" >/dev/null; k wait --for=condition=Ready pod/reader --timeout=120s >/dev/null
rec reader_node "$(k get pod reader -o jsonpath='{.spec.nodeName}')"
rec reader_sees "$(k exec reader -- cat /data/note)"
rec rwo_two_pods_one_node "$(k get pod writer reader -o jsonpath='{range .items[*]}{.status.phase} {end}' | sed 's/ $//')"

step "5. What the requested size does and doesn't do"
rec claim_capacity "$(k get pvc data -o jsonpath='{.status.capacity.storage}')"
k exec writer -- sh -c 'dd if=/dev/zero of=/data/big bs=1M count=50 2>/dev/null'
rec wrote_into_10Mi "$(k exec writer -- du -m /data/big | cut -f1) MiB"
k exec writer -- rm -f /data/big
X=$(k patch pvc data -p '{"spec":{"resources":{"requests":{"storage":"20Mi"}}}}' 2>&1 || true)
rec expand_attempt "$(echo "$X" | grep -o 'only dynamically provisioned pvc can be resized and the storageclass that provisions the pvc must support resize' || echo "allowed: $X")"

step "6. Protection: a claim in use isn't deleted until its pods are gone"
k delete pvc data --wait=false >/dev/null; sleep 3
rec deleted_claim_while_used "$(k get pvc data -o jsonpath='{.metadata.deletionTimestamp}' | sed 's/.\+/Terminating/') $(phase pvc data)"
rec claim_finalizer "$(k get pvc data -o jsonpath='{.metadata.finalizers[0]}')"
rec pod_still_reads "$(k exec reader -- cat /data/note)"
k delete pod writer reader reader-elsewhere --wait=true >/dev/null
k wait --for=delete pvc/data --timeout=60s >/dev/null
T0=$(date +%s); for _ in $(seq 60); do k get pv "$PV" >/dev/null 2>&1 || break; sleep 1; done
rec pv_deleted_seconds "$(( $(date +%s) - T0 ))"
rec pv_after_claim_deleted "$(k get pv "$PV" >/dev/null 2>&1 && echo still-there || echo gone)"
for _ in $(seq 60); do dk exec pv-worker test -e "/var/local-path-provisioner/${PV}_default_data" || break; sleep 1; done
rec data_dir_after_delete "$(dk exec pv-worker test -e "/var/local-path-provisioner/${PV}_default_data" && echo present || echo removed)"

step "7. ReadWriteOncePod"
k apply -f "$K8S/rwop.yaml" >/dev/null; k wait --for=condition=Ready pod/solo-1 --timeout=120s >/dev/null
k apply -f "$K8S/rwop-second.yaml" >/dev/null
rec rwop_event "$(wait_event solo-2 'unavailable due to PersistentVolumeClaim with ReadWriteOncePod access mode already in-use by another pod')"
rec rwop_second_phase "$(phase pod solo-2)"
k delete pod solo-1 --wait=true >/dev/null
k wait --for=condition=Ready pod/solo-2 --timeout=120s >/dev/null
rec rwop_after_first_deleted "$(phase pod solo-2)"

step "8. Retain: the data outlives the claim"
k apply -f "$K8S/keep-class.yaml" >/dev/null; k wait --for=condition=Ready pod/kept-user --timeout=120s >/dev/null
KPV=$(k get pvc kept -o jsonpath='{.spec.volumeName}'); KNODE=$(k get pod kept-user -o jsonpath='{.spec.nodeName}')
k delete pod kept-user --wait=true >/dev/null; k delete pvc kept --wait=true >/dev/null
wait_phase pv "$KPV" Released 30 || true
rec retained_pv_phase "$(phase pv "$KPV")"
rec retained_data "$(dk exec "$KNODE" cat "/var/local-path-provisioner/${KPV}_default_kept/precious")"
k delete pod static-user --wait=true >/dev/null; k delete pvc static-claim --wait=true >/dev/null
wait_phase pv static-pv Released 30 || true
rec static_pv_after_claim_deleted "$(phase pv static-pv)"
sed 's/static-claim/static-claim-2/' "$K8S/static-claim.yaml" | k apply -f - >/dev/null; sleep 20
rec new_claim_vs_released_pv "$(phase pvc static-claim-2)"
k patch pv static-pv --type json -p '[{"op":"remove","path":"/spec/claimRef"}]' >/dev/null
T0=$(date +%s); wait_phase pvc static-claim-2 Bound 120 || true
rec after_claimref_removed "$(phase pvc static-claim-2) to $(k get pvc static-claim-2 -o jsonpath='{.spec.volumeName}')"
rec rebind_seconds "$(( $(date +%s) - T0 ))"
rec old_data_on_reused_pv "$(dk exec pv-worker cat /mnt/disks/vol1/f)"

echo; echo "results in $OUT"
