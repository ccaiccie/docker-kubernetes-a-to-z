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
lt() { if awk -v a="$(v "$1")" -v b="$2" 'BEGIN{exit !(a!="" && a<b)}'; then ok "$3 ($(v "$1") s)"; else no "$3" "$(v "$1")"; fi; }
check rs_pods 3 "the ReplicaSet runs 3 pods"
check rs_pod_owner ReplicaSet/rs-demo "each pod is owned by the ReplicaSet"
check rs_pod_name_prefix 1 "pod names are the ReplicaSet name plus a random suffix"
lt two_deleted_replaced_s 20 "two deleted pods are replaced"
check pods_after_stray 3 "a stray pod with the same label is acquired, and the extra pod removed"
check stray_survived deleted "...the stray one was the pod removed"
check existing_pods_color blue "changing the template doesn't touch existing pods"
check replacement_pod_color green "...only new pods get the new template"
check rs_name_is_deploy_plus_hash yes "a Deployment's ReplicaSet is named deployment-name + pod-template-hash"
check pod_has_hash_label 3 "its pods carry the pod-template-hash label"
check ownership_chain "ReplicaSet -> Deployment" "pod → ReplicaSet → Deployment"
check deploy_conditions "Available=True,Progressing=True" "the Deployment reports Available and Progressing"
[ "$(v spread_over_nodes)" -ge 2 ] 2>/dev/null && ok "pods spread over $(v spread_over_nodes) nodes" || no "spread" "$(v spread_over_nodes)"
lt scale_to_6_s 30 "scale to 6"
check ready_at_6 6 "...6 ready"
check originals_survived_scale_down 3 "scaling back down removed the newer pods, keeping the 3 originals"
check deletion_cost_pod_removed yes "the pod with the lowest deletion cost went first"
check rs_replicas_after_manual_scale 3 "a manual scale of the ReplicaSet is reverted by the Deployment"
check pods_after_manual_scale 3 "...back to 3 pods"
check rs_recreated_same_name yes "a deleted ReplicaSet is recreated with the same name"
lt deleted_rs_recovered_s 60 "...and the pods come back"
check ready_after_rs_delete 3 "3 ready again"
check after_orphan_delete "deploy=0 rs=1 pods=3" "--cascade=orphan deletes only the Deployment"
check orphaned_rs_owner none "...the ReplicaSet is left without an owner"
check readopted_rs_owner Deployment "re-applying the Deployment adopts it again"
check readopted_rs_count 1 "...without creating a second ReplicaSet"
check after_cascade_delete "deploy=0 rs=0 pods=0" "a normal delete removes everything"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
