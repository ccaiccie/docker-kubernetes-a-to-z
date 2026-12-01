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
check open_matrix 'local=ok dev-client=ok dev-tester=ok scraper=ok' 'no policy: everyone reaches prod/web'
check open_metrics_port ok '...including port 8080'
check ns_name_label monitoring 'namespaces carry kubernetes.io/metadata.name'
check deny_matrix 'local=blocked dev-client=blocked dev-tester=blocked scraper=blocked' 'default-deny in prod: even prod pods blocked'
check same_ns_matrix 'local=ok dev-client=blocked dev-tester=blocked scraper=blocked' 'allow-same-namespace: only prod pods'
check mon_metrics ok 'monitoring by name label, port metrics: 8080 ok'
check mon_http blocked '...port 80 blocked'
check mon_dev_metrics blocked '...dev blocked on 8080'
check and_matrix 'local=blocked dev-client=blocked dev-tester=ok scraper=blocked' 'one from element (AND): only testers in dev'
check and_describe '1 From block(s)' '...describe shows one From block'
check or_matrix 'local=blocked dev-client=ok dev-tester=ok scraper=blocked' 'two from elements (OR): all of dev'
check or_describe '2 From block(s)' '...describe shows two From blocks'
check ipblock_cidr 10.244.0.0/16 'ipBlock over the pod range'
check ipblock_matrix 'local=ok dev-client=ok dev-tester=blocked scraper=ok' '...except the tester /32'
check range_80 ok 'port 80-8080 (endPort): 80 ok'
check range_8080 ok '...8080 ok'
check range_dev blocked '...dev still blocked'
check final_policies default-deny-ingress 'only the default deny remains'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
