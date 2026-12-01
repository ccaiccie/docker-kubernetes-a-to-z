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
check sel_fetch 'connection refused' 'wrong selector: connection refused'
check sel_endpoints 0 '...no endpoints'
check sel_selector 'wbe vs pod label web' '...selector wbe vs label web'
check sel_dns_ok resolves '...DNS still resolves the Service'
check port_fetch 'connection refused' 'wrong targetPort: refused'
check port_endpoints '2 ready, port 8080' '...endpoints ready, on port 8080'
check pod_ip_direct ok '...the pod answers on its own IP'
check fixed_fetch ok 'targetPort fixed: works'
check unready_endpoints '0 ready of 2' 'pods unready: 0 ready endpoints'
check unready_fetch 'connection refused' '...Service refuses'
check unready_pods_running 2 '...though both pods are Running'
check ready_again '2 ready; ok' 'ready again: works'
check other_short_name 'bad address (DNS)' "other namespace, short name: doesn't resolve"
check other_ns_name ok '...web.default works'
check other_fqdn ok '...the FQDN works'
check other_search other.svc.cluster.local '...search list starts with its own namespace'
check outage_name 'bad address (DNS)' 'CoreDNS scaled to 0: names fail'
check outage_ip ok '...the ClusterIP still works'
check dns_back ok 'CoreDNS back: names work'
check deny_fetch 'timed out' 'default-deny ingress: timed out'
check deny_endpoints '2 ready' '...endpoints still ready'
check policies default-deny-ingress '...the policy is visible'
check allow_fetch ok 'allow rule for the client: works'
check allow_other_ns 'timed out' "...other namespace's client still blocked"
check policies_removed ok 'policies removed: open again'
check kube_proxy_pods 2 'kube-proxy running on both nodes'
check kube_proxy_mode iptables '...iptables mode'
check svc_rules 'rules for default/web present' '...rules for the Service exist'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
