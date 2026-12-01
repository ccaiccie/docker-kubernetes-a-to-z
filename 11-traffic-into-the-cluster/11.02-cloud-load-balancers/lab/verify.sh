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
check aws_ip assigned 'AWS annotations on kind: an IP is assigned anyway'
check aws_answers ok '...and it answers'
check azure-internal_ip assigned 'Azure "internal" annotation: assigned anyway'
check azure-internal_answers ok '...and answers'
check gke-internal_ip assigned 'GKE "internal" annotation: assigned anyway'
check gke-internal_answers ok '...and answers'
check aws_annotation_kept internet-facing 'annotations are stored unchanged'
check azure_internal_ip_same_pool yes '"internal" got an address from the same pool'
check other_class_external_ip '<pending>' 'loadBalancerClass example.com/internal-vip: MetalLB ignores it'
check other_class_has_nodeport yes '...but a NodePort is still allocated'
check class_immutable 'may not change once set' 'loadBalancerClass is immutable'
check class_on_clusterip "may only be used when \`type\` is 'LoadBalancer'" 'loadBalancerClass only on type LoadBalancer'
check class_unprefixed_allowed 1 'an unprefixed class name is accepted'
check metallb_finalizers '' 'no load-balancer-cleanup finalizer without a cloud controller'
check no_nodeport_nodeport '' 'allocateLoadBalancerNodePorts=false: no NodePort'
check no_nodeport_answers ok '...and the LoadBalancer IP still answers'
check ipmode VIP 'ipMode is VIP'
check fixed_ip_matches yes 'metallb.io/loadBalancerIPs: got the requested IP'
check fixed_ip_answers ok '...and it answers'
check legacy_field_honored yes 'deprecated spec.loadBalancerIP still honored by MetalLB'
check legacy_field_warning none '...with no deprecation warning'
check ranges_none ok 'no source ranges: reachable'
check ranges_other_net failed 'source ranges 10.0.0.0/8: this host blocked'
check ranges_this_host ok "source ranges = this host's /32: reachable"
check ranges_nodeport_still ok '...the NodePort was never restricted'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
