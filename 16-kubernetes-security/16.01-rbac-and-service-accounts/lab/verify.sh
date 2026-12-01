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
check admin_whoami 'kubernetes-admin groups=kubeadm:cluster-admins,system:authenticated' 'kind admin: user kubernetes-admin, group kubeadm:cluster-admins'
check admin_cert_subject 'CN=kubernetes-admin,O=kubeadm:cluster-admins' '...from the client certificate: CN = user, O = group'
check admin_cert_issuer CN=kubernetes '...signed by the cluster CA'
check builtin_clusterroles 'cluster-admin,admin,edit,view' 'built-in ClusterRoles exist'
check csr_before_approval Pending 'CSR for jane: pending until approved'
check csr_after_approval Approved '...approved'
check jane_cert_subject 'CN=jane,O=dev-team' "jane's certificate: CN=jane, O=dev-team"
check jane_cert_days 1 '...valid for one day (expirationSeconds)'
check jane_whoami 'jane groups=dev-team,system:authenticated' 'kubectl auth whoami as jane'
check jane_list_pods_no_rbac 'User "jane" cannot list resource "pods" in API group "" in the namespace "dev"' 'authenticated, not authorized: Forbidden'
check jane_can_list_pods_no_rbac no '...can-i: no'
check jane_list_pods_dev allowed 'Role + RoleBinding: list pods in dev'
check jane_can_list_pods_default no '...not in default'
check jane_can_delete_pods_dev no '...cannot delete'
check jane_can_get_secrets_dev no '...cannot read secrets'
check jane_create_deploy_dev allowed 'group dev-team bound to edit: create a Deployment in dev'
check jane_can_create_deploy_default no '...not in default'
check edit_can_get_secrets yes 'edit includes reading Secrets'
check edit_can_create_rolebindings no 'edit cannot create RoleBindings'
check edit_can_create_roles no '...or Roles'
check jane_nodes_before 'cannot list resource "nodes" in API group "" at the cluster scope' 'nodes: Forbidden at cluster scope'
check jane_nodes_after '1 node(s)' 'ClusterRole + ClusterRoleBinding: nodes visible'
check jane_binds_pod_reader_to_bob allowed 'jane can bind a role she holds (pod-reader) to bob'
check jane_binds_admin_to_herself 'is attempting to grant RBAC permissions not currently held' '...but not admin to herself: escalation blocked'
check token_files 'ca.crt,namespace,token' 'pod with a ServiceAccount: token, ca.crt, namespace'
check no_token_pod '0 files' 'automountServiceAccountToken false: no token'
check default_sa_pod default 'no serviceAccountName: the default ServiceAccount'
check token_subject system:serviceaccount:dev:app 'token subject: system:serviceaccount:dev:app'
check token_audience https://kubernetes.default.svc.cluster.local '...audience: the API server'
check token_lifetime_seconds 31536000 '...exp one year (extended, as in the docs)'
check token_warnafter_seconds 3607 '...warnafter after 3607 s'
check token_bound_to_pod app '...bound to the pod'
check secrets_in_dev 0 'no long-lived token Secrets created'
check in_pod_call_before '403 Forbidden' 'API call from the pod before binding: 403'
check in_pod_call_after '"kind":"PodList"' '...after binding: a PodList'
check sa_can_delete_pods no 'ServiceAccount cannot delete pods'
check admin_impersonates_jane yes 'admin can check access as jane (--as)'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
