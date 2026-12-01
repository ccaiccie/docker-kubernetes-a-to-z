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
check open_matrix 'b->a=ok c->a=ok' 'no policy: tenants reach tenant-a'
check cnp_api_before 0 'no policy.networking.k8s.io API before the CRD'
check cnp_namespaced false 'ClusterNetworkPolicy is cluster-scoped'
check cnp_versions 'v1alpha2,v1beta1*' 'served v1alpha2 and v1beta1 (stored)'
check cnp_bundle 'v0.3.1 standard' 'bundle v0.3.1, standard channel'
check reject_priority 'should be less than or equal to 1000' 'priority 1001 rejected'
check reject_tier 'Unsupported value: "Developer"' 'tier Developer rejected'
check reject_allow 'Unsupported value: "Allow"' 'action Allow rejected (renamed Accept)'
check accept_accept accepted 'action Accept accepted'
check cnp_created 'isolate-tenant-a-from-b Admin 10' 'Admin-tier Deny created (tier, priority columns)'
check cnp_matrix 'b->a=ok c->a=ok' '...but not enforced by kindnet'
check kindnet_can_read_cnp no "kindnet's service account can't read ClusterNetworkPolicies"
check kindnet_can_read_np yes '...it can read NetworkPolicies'
check cnp_list 'baseline-default-deny:Baseline:100,isolate-tenant-a-from-b:Admin:10,pass-monitoring:Admin:5' 'Baseline and Pass policies accepted too'
check baseline_matrix 'b->a=ok c->a=ok' '...traffic unchanged'
check np_matrix 'b->a=blocked c->a=ok' 'namespaced NotIn workaround: tenant-b blocked, tenant-c ok'
check alice_delete_np yes 'tenant-a admin can delete NetworkPolicies'
check alice_create_cnp no '...cannot create ClusterNetworkPolicies'
check alice_delete_cnp no '...cannot delete ClusterNetworkPolicies'
check alice_deleted_np yes 'Alice deleted the protective policy'
check after_alice_matrix 'b->a=ok c->a=ok' '...and tenant-b reaches tenant-a again'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
