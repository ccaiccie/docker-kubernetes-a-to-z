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
check kustomize_version v5.8.1 'kubectl has Kustomize v5.8.1 built in'
check prod_names 'prod-web,prod-web,prod-web-settings-<hash>' 'prod: namePrefix, ConfigMap name with a content hash'
check prod_namespace prod '...namespace prod'
check deployment_refs_hashed_cm 2 '...the Deployment references the hashed name'
check prod_image nginx:alpine 'images transformer: nginx:alpine'
check prod_replicas 3 'replicas: 3'
check selector_has_env prod 'labels with includeSelectors reach the selector'
check prod_patch memory:64Mi 'strategic merge patch adds a memory limit'
check dev_log_level debug 'dev: generator merge sets LOG_LEVEL=debug'
check dev_greeting hello '...keeps GREETING from the base'
check dev_replicas 1 '...1 replica'
check dev_cm_differs yes "...so dev's ConfigMap hash differs from prod's"
check dev_ready 1 'dev applied: 1 ready'
check prod_ready 3 'prod applied: 3 ready'
check prod_env_in_pod 'hello info' 'pod environment from the generated ConfigMap'
check diff_unchanged exit=0 'kubectl diff -k: no changes'
check diff_exit_changed exit=1 'after editing the base: diff reports changes'
check diff_mentions 2 '...a new ConfigMap name in two places'
check revision_change '1 -> 2' 'apply: the Deployment rolls to revision 2'
check new_greeting_in_pod hi '...pods have the new value'
check prod_configmaps_left 2 'the old ConfigMap is left behind'
check delete_with_changed_source 'configmaps "dev-web-settings-<new hash>" not found' 'delete -k after the change: fails on the new name'
check dev_left_after_delete 'configmap/dev-web-settings-<old hash>' '...and the old ConfigMap is orphaned'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
