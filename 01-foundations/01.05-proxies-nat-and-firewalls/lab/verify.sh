#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "$0")"; [ -f results.txt ] || { echo "run ./lab.sh first"; exit 1; }; . ./results.txt
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }
check "reverse proxy reaches the private app"                    '[[ "$rp_line" == pnf-app* ]]'
check "app sees the proxy as remote_addr, client in XFF"         '[[ "$rp_line" == *"remote_addr=10.77.0.3 x_forwarded_for=203.0.113.50" ]]'
check "internet host cannot reach a private address directly"    '[ "$rp_direct_exit" != 0 ]'
check "LAN client has no way out without the proxy"              '[ "$fp_noproxy_exit" != 0 ]'
check "forward proxy fetches the page; web sees the proxy"       '[[ "$fp_line" == "pnf-web remote_addr=203.0.113.3 "* ]]'
check "client sends an absolute URL to a forward proxy"          '[ "$fp_reqline" = "GET http://203.0.113.80/ HTTP/1.1" ]'
check "proxy policy blocks a host not on the allow list (403)"   '[ "$fp_blocked" = 403 ]'
check "routing without NAT times out (no route back)"            '[ "$nonat_exit" = 28 ]'
check "MASQUERADE: web sees the router address"                  '[[ "$masq_line" == "pnf-web remote_addr=203.0.113.2 "* ]]'
check "DNAT port forward: app sees the real client address"      '[[ "$dnat_line" == "pnf-app remote_addr=203.0.113.50 "* ]]'
check "without a firewall, NAT did not stop direct access"       '[[ "$nofw_app" == pnf-app* && "$nofw_client" == pnf-client* ]]'
check "firewall blocks direct access to the private app"         '[ "$fw_direct_exit" != 0 ]'
check "firewall still allows the forwarded port"                 '[[ "$fw_dnat" == pnf-app* ]]'
check "firewall allows outbound to web, replies come back"       '[[ "$fw_out" == pnf-web* ]]'
check "firewall blocks egress to a non-allowed host"             '[ "$fw_egress_exit" != 0 ]'
check "Docker publish on 127.0.0.1 works"                        '[[ "$pub_port" == *"127.0.0.1:8095"* && "$pub_line" == pnf-pub* ]]'
echo "INFO  $iptables_version · router interfaces: $router_ifaces · DROP-policy packets: $fw_policy_drops"
echo "INFO  Docker publish: the backend saw ${pub_line#*remote_addr=}"
echo "INFO  MASQUERADE rule matched $masq_pkts packet(s) (NAT rules see only the first packet of each connection)"
echo; echo "$pass passed, $fail failed"; [ "$fail" -eq 0 ]
