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
check pod_names "web-0,web-1,web-2" "stable, ordinal pod names"
check web1_created_after_web0_ready yes "web-1 was created only after web-0 was Ready"
check web2_created_after_web1_ready yes "web-2 only after web-1 was Ready"
check startup_order "web-0,web-1,web-2" "start-up order 0, 1, 2"
check pvcs "data-web-0=Bound,data-web-1=Bound,data-web-2=Bound" "one PVC per pod from volumeClaimTemplates"
check storage_class standard "provisioned by kind's default StorageClass"
check headless_cluster_ip None "the governing Service is headless"
check dns_per_pod 3 "each pod has its own DNS name"
check dns_service_returns_all 3 "the Service name returns all 3 pod IPs"
check page_web1 "web-1 v1 first-boot=<t> boots=1" "each pod serves its own identity"
check recreated_name web-1 "a deleted pod comes back with the same name"
check same_pvc data-web-1 "...and the same PVC"
check same_first_boot yes "...and its data"
check page_after_delete "web-1 v1 first-boot=<t> boots=2" "...boot counter now 2"
check ip_changed yes "its IP changed"
check dns_follows_new_ip yes "...and its DNS name followed"
check scale_down_order "web-2,web-1" "scale down removes the highest ordinal first"
check pvcs_after_scale_down 3 "PVCs are kept on scale-down"
check scale_up_reattached yes "scale back up: web-2 gets its old volume and data"
check page_web2_after_scale "web-2 v1 first-boot=<t> boots=2" "...boot counter 2"
check partition2_versions "web-0:v1,web-1:v1,web-2:v2" "partition 2: only web-2 updated"
check partition0_update_order "web-1,web-0" "partition 0: the rest updated, highest ordinal first"
check all_versions "web-0:v2,web-1:v2,web-2:v2" "all on v2"
check boots_web0 boots=2 "updates restart pods on the same volume"
[ "$(v parallel_creation_spread_s)" -le 2 ] 2>/dev/null && ok "Parallel: all pods created together ($(v parallel_creation_spread_s) s apart)" || no "parallel" "$(v parallel_creation_spread_s)"
check parallel_pvcs 3 "...each with its PVC"
check fast_pvcs_after_delete 0 "whenDeleted: Delete removes the PVCs with the StatefulSet"
check web_pvcs_after_delete 3 "the default (Retain) keeps them"
check web_retention_default Bound "...and they stay Bound"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
