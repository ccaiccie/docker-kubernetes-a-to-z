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
check open_matrix 'dns=ok api=ok other=ok ext-a=ok ext-b=ok' 'no policy: DNS, api, other namespace and both external hosts reachable'
check ext_outside_pod_range yes 'the external hosts are outside the pod range'
check open_apiserver open '...and the API server'
check api_service_vs_endpoint '443 -> 6443' 'kubernetes Service port 443 points at endpoint port 6443'
check deny_matrix 'dns=fails api=dns other=dns ext-a=blocked ext-b=blocked' 'default deny egress: DNS fails, names give bad address, IPs time out'
check deny_api_podip blocked '...the api pod IP too'
check deny_visitor_to_api ok '...but ingress to app (and its replies) still works'
check deny_apiserver closed '...the API server is blocked'
check dns_matrix 'dns=ok api=blocked other=blocked ext-a=blocked ext-b=blocked' 'allow DNS: names resolve, connections still blocked'
check dep_matrix 'dns=ok api=ok other=blocked ext-a=blocked ext-b=blocked' 'allow client->api by pod label: only api'
check dep_api_podip ok '...by pod IP too'
check ext_matrix 'dns=ok api=ok other=blocked ext-a=ok ext-b=blocked' 'ipBlock /32: only ext-a'
check internet_except 10.244.0.0/16 '0.0.0.0/0 except the pod range'
check internet_matrix 'dns=ok api=ok other=blocked ext-a=ok ext-b=ok' '...external hosts ok, other namespace (via its Service IP) blocked'
check internet_web_podip blocked '...other namespace by pod IP blocked'
check apiserver_policy_port_443 closed 'API server ipBlock with the Service port 443: blocked'
check apiserver_policy_port_6443 open '...with the endpoint port 6443: open'
check allow_all_matrix 'dns=ok api=ok other=ok ext-a=ok ext-b=ok' 'allow-all egress: everything reachable again'
check final_policies allow-dns,client-to-api,default-deny-egress 'the three base policies remain'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
