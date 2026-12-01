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
check helm_version v4.3.2 'Helm v4.3.2'
check lint '1 chart(s) linted, 0 chart(s) failed' 'helm lint passes'
check template_kinds ConfigMap,Deployment,Service 'helm template renders 3 objects'
check template_set_replicas 2 '--set replicaCount=2'
check template_prod_greeting '"hello from prod"' 'values-prod.yaml'
check install_status 'deployed revision=1' 'install: deployed, revision 1'
check install_notes 'demo-web is running 1 replica(s), greeting "hello".' 'NOTES rendered'
check ready_after_install 1 '1 ready replica'
check release_secret 'sh.helm.release.v1.demo.v1:helm.sh/release.v1' 'release stored as a Secret of type helm.sh/release.v1'
check field_managers 'helm:Apply,kube-controller-manager:Update' 'Helm 4 used server-side apply (manager helm, operation Apply)'
check upgrade_status 'deployed revision=2' 'upgrade: revision 2'
check ready_after_upgrade 3 '3 ready replicas'
check greeting_in_pod 'hello from prod' 'new config in the pod'
check checksum_changed yes 'checksum annotation changed, pods rolled'
check user_values '{"replicaCount":3,"greeting":"hello from prod"}' 'helm get values shows the user values'
check failed_upgrade_exit nonzero 'bad image tag: upgrade fails'
check failed_upgrade_seconds_ok yes '...after waiting for the timeout'
check history '1:superseded,2:superseded,3:failed,4:deployed' '--rollback-on-failure: revision 3 failed, 4 restored'
check image_after_rollback nginx:alpine '...image back to nginx:alpine'
check ready_after_failed 3 '...3 ready'
check rollback_status 'deployed revision=5' 'helm rollback 1: revision 5'
check replicas_after_rollback 1 '...1 replica'
check greeting_after_rollback hello '...greeting hello'
check release_secrets 5 '5 release Secrets'
check after_uninstall_objects 0 'uninstall removes the objects'
check after_uninstall_secrets 0 '...and the release history'
check namespace_left Active '...but not the namespace'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
