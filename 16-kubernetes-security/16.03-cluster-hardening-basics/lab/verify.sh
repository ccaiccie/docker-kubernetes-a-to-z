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
check api_listens_on 127.0.0.1 'kind publishes the API server on 127.0.0.1 only'
check anon_version v1.37.0 'anonymous: /version answered'
check anon_healthz ok 'anonymous: /readyz answered'
check anon_secrets '403 secrets is forbidden: User "system:anonymous" cannot list resource "secrets" in API group "" in the namespace "default"' 'anonymous: secrets forbidden'
check authorization_mode Node,RBAC 'authorization modes: Node,RBAC'
check admission_plugins NodeRestriction 'extra admission plugin: NodeRestriction'
check anonymous_auth_flag 'not set (default true)' 'anonymous auth left at its default'
check secrets_encryption 'not configured' 'no encryption at rest configured (see 13.02)'
check public_info_viewer 'system:authenticated system:unauthenticated' 'system:public-info-viewer bound to unauthenticated too'
between apiserver_restart_seconds 1 300 'API server restarted with the audit flags'
check audit_flags 2 '...two --audit flags'
check audit_events present 'audit events in the API server log'
check secret_get_by_admin 'Metadata 200' 'secret read: logged at Metadata, 200'
check secret_value_in_audit 0 "...the secret's value is not in the log"
check impersonated_get 'kubernetes-admin as mallory 403' 'impersonation logged: admin as mallory, 403'
check configmap_level RequestResponse 'configmap in audit-demo: RequestResponse'
check configmap_value_in_audit yes "...its value is in the log"
check pods_not_audited 0 'level None: no pod events'
between policy_active_seconds 0 60 'validating admission policy active'
check latest_in_enforced rejected 'enforced namespace: :latest rejected'
check latest_message "ValidatingAdmissionPolicy 'pinned-image-tags' with binding 'pinned-image-tags' denied request: every container image must have a pinned tag (not :latest)" '...with the policy message'
check untagged_in_enforced rejected '...no tag rejected'
check pinned_in_enforced accepted '...pinned tag accepted'
check latest_in_sandbox accepted 'unlabelled namespace: not matched by the binding'
check warn_message "Warning: Validation failed for ValidatingAdmissionPolicy 'team-label' with binding 'team-label': Deployments should carry a team label" 'Warn action: a warning'
check warn_created 'deployment.apps/nolabel created' '...and the Deployment is created'
check audit_annotation 'Deployments should carry a team label' 'Audit action: failure annotated in the audit event'
check labelled_warning 0 'labelled Deployment: no warning'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
