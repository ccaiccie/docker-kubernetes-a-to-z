#!/usr/bin/env bash
# Checks results.txt from ./lab.sh. Exit code 0 only if every check passes.
cd "$(dirname "$0")"
R=results.txt
[ -f "$R" ] || { echo "run ./lab.sh first"; exit 1; }
pass=0; fail=0
v() { grep -m1 "^$1=" "$R" | cut -d= -f2-; }
ok() { echo "PASS  $1"; pass=$((pass+1)); }
no() { echo "FAIL  $1 (got '$2')"; fail=$((fail+1)); }
check() { if [ "$(v "$1")" = "$2" ]; then ok "$3"; else no "$3" "$(v "$1")"; fi; }
between() { x=$(v "$1"); if [ "$x" -ge "$2" ] 2>/dev/null && [ "$x" -le "$3" ]; then ok "$4"; else no "$4" "$x"; fi; }
check default_class standard 'kind installs one default StorageClass: standard'
check default_provisioner rancher.io/local-path '...backed by the local-path provisioner'
check default_binding_mode WaitForFirstConsumer '...which waits for a pod before binding'
check default_reclaim Delete '...and deletes volumes with their claims'
check default_expansion 'not set' '...and does not allow expansion'
check provisioner_pod Running 'the provisioner runs as an ordinary pod'
check provisioner_base_path /var/local-path-provisioner '...writing under /var/local-path-provisioner'
check csi_drivers 0 'no CSI drivers installed in kind'
check pvs_at_start 0 'no PersistentVolumes at the start'
check static_pv_phase_before_claim Available 'static PV: Available before any claim'
check static_claim 'Bound to static-pv' '500Mi claim binds to the 1Gi PV'
check static_claim_asked_got '500Mi 1Gi' '...and gets the whole 1Gi'
check static_pv_claim_ref default/static-claim 'the PV records its claim (claimRef)'
check too_big_phase Pending '5Gi claim: no PV big enough, stays Pending'
check too_big_event 'no volume plugin matched name: kubernetes.io/no-provisioner' '...and nothing can provision one'
check static_user_node pv-worker 'pod using the local PV is placed on its node'
check static_file_on_node static-data '...and writes land in /mnt/disks/vol1 on that node'
check omitted_class_becomes standard 'no storageClassName: default class filled in'
check empty_class_stays '(empty)' 'storageClassName "": stays empty'
check data_phase_no_pod Pending 'WaitForFirstConsumer: Pending with no pod'
check data_event_no_pod 'waiting for first consumer to be created before binding' '...with an event that says why'
check empty_class_event 'no persistent volumes available for this claim and no storage class is set' 'empty class: only a pre-made PV would do'
check standard_pvs_before_consumer 0 'no volume created before the pod'
between bind_seconds_after_pod 1 120 'pod created: volume provisioned and bound'
check pv_named_after_claim_uid yes 'dynamic PV named pvc-<claim UID>'
check pv_provisioned_by rancher.io/local-path '...annotated with its provisioner'
check pv_reclaim Delete '...inherits reclaimPolicy Delete'
check pv_source 'hostPath /var/local-path-provisioner/pvc-UID_default_data' '...is a hostPath directory'
check pv_node_affinity pv-worker '...pinned to the node the pod ran on'
check writer_note hello-from-writer "pod's file is in that directory on the node"
check elsewhere_event "didn't match PersistentVolume's node affinity" 'pod forced onto the other worker: unschedulable'
check elsewhere_phase Pending '...stays Pending'
check reader_node pv-worker 'pod with no node choice: scheduler picks the PV node'
check reader_sees hello-from-writer '...and sees the data'
check rwo_two_pods_one_node 'Running Running' 'RWO: two pods on one node both run'
check claim_capacity 10Mi 'claim capacity: 10Mi'
check wrote_into_10Mi '50 MiB' '...local-path does not enforce it (50 MiB written)'
check expand_attempt 'only dynamically provisioned pvc can be resized and the storageclass that provisions the pvc must support resize' 'expansion refused by the API server'
check deleted_claim_while_used 'Terminating Bound' 'deleting a claim in use: Terminating, still Bound'
check claim_finalizer kubernetes.io/pvc-protection '...held by the pvc-protection finalizer'
check pod_still_reads hello-from-writer '...pods keep working'
check pv_after_claim_deleted gone 'pods gone, claim gone: Delete removes the PV'
between pv_deleted_seconds 0 60 '...within a minute'
check data_dir_after_delete removed '...and the directory on the node'
check rwop_event 'unavailable due to PersistentVolumeClaim with ReadWriteOncePod access mode already in-use by another pod' 'RWOP: second pod on the same node refused'
check rwop_second_phase Pending '...Pending'
check rwop_after_first_deleted Running '...runs once the first pod is gone'
check retained_pv_phase Released 'Retain class: PV Released after its claim is deleted'
check retained_data precious '...and the data is still on the node'
check static_pv_after_claim_deleted Released 'static PV: Released too'
check new_claim_vs_released_pv Pending 'a new claim does not bind to a Released PV'
check after_claimref_removed 'Bound to static-pv' 'remove claimRef: PV Available, new claim binds'
between rebind_seconds 0 120 '...on the next controller pass'
check old_data_on_reused_pv static-data '...and the new owner sees the old data'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
