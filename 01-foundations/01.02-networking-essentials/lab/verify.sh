#!/usr/bin/env bash
set -uo pipefail
pass=0; fail=0
c() { docker run --rm --network nx-net alpine sh -c "$1" 2>/dev/null; }
check() { if [ "$2" = "$3" ]; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1 (got '$2', expected '$3')"; fail=$((fail+1)); fi; }
docker inspect nx-server >/dev/null 2>&1 || { echo "run ./lab.sh first"; exit 1; }
check "network subnet is 10.89.0.0/24"                 "$(docker network inspect nx-net --format '{{(index .IPAM.Config 0).Subnet}}')" "10.89.0.0/24"
check "client gets an address inside the subnet"        "$(c "ip -4 addr show eth0 | grep -o 'inet 10\.89\.0\.[0-9]*/24' | cut -d. -f1-3")" "inet 10.89.0"
check "default route goes via the gateway 10.89.0.1"    "$(c "ip route | awk '/^default/{print \$3}'")" "10.89.0.1"
check "/26 broadcast is 192.168.1.63"                   "$(c 'ipcalc -b 192.168.1.10/26')" "BROADCAST=192.168.1.63"
check "resolver is Docker embedded DNS 127.0.0.11"      "$(c "awk '/^nameserver/{print \$2}' /etc/resolv.conf")" "127.0.0.11"
check "nx-server resolves to its container IP"          "$(c 'getent hosts nx-server | cut -d" " -f1')" "$(docker inspect -f '{{.NetworkSettings.Networks.nx-net.IPAddress}}' nx-server 2>/dev/null || docker inspect -f '{{(index .NetworkSettings.Networks "nx-net").IPAddress}}' nx-server)"
check "TCP 9000 answers"                                "$(c 'echo hi | nc -w 2 nx-server 9000')" "pong-from-tcp"
check "TCP 9999 is refused (exit 1)"                    "$(c 'nc -w 2 -z nx-server 9999; echo $?')" "1"
check "HTTP 8080 returns 200 OK"                        "$(c 'wget -S -O /dev/null http://nx-server:8080/ 2>&1 | grep -o "HTTP/1.1 [0-9]* [A-Za-z ]*" | head -1')" "HTTP/1.1 200 OK"
check "HTTP 8081 returns 404 Not Found"                 "$(c 'wget -S -O /dev/null http://nx-server:8081/ 2>&1 | grep -o "HTTP/1.1 404 Not Found" | head -1')" "HTTP/1.1 404 Not Found"
echo; echo "$pass passed, $fail failed"; [ "$fail" -eq 0 ]
