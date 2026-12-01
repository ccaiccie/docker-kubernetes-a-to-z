#!/bin/sh
# Runs INSIDE the nx-client container.
run() { printf '\n\033[1;36m$ %s\033[0m\n' "$*"; sh -c "$*"; echo "  (exit status: $?)"; }
part() { printf '\n\033[1;34m=== %s ===\033[0m\n' "$*"; }
part "3. My address, my routes, subnet math"
run 'ip -4 addr show eth0 | grep inet'
run 'ip route'
run 'ipcalc -n -b -m 10.89.0.0/24'
run 'ipcalc -n -b -m 192.168.1.10/26'
part "4. DNS: Docker embedded resolver"
run 'grep nameserver /etc/resolv.conf'
run 'getent hosts nx-server'
part "5. Reachability"
run 'ping -c 2 nx-server'
part "6. TCP: a listening port vs a closed port"
run 'echo hi | nc -w 2 nx-server 9000'
run 'nc -w 2 -z nx-server 9999'
part "7. HTTP is text: status line + headers"
run 'wget -S -O - http://nx-server:8080/ 2>&1'
run 'wget -S -O - http://nx-server:8081/missing 2>&1'
