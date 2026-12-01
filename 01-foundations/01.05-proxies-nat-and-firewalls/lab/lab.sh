#!/usr/bin/env bash
# Lesson 01.05 lab: proxies, NAT and firewalls on private Docker networks.
#   pnf-lan  10.77.0.0/24    "private office LAN"   (--internal: no route to the real internet)
#   pnf-wan  203.0.113.0/24  "the internet"         (RFC 5737 documentation range, --internal)
# Creates: networks pnf-lan pnf-wan pnf-pub, containers pnf-*, image pnf-router. cleanup.sh removes them all.
# iptables rules run ONLY inside the lab containers' own network namespaces, never on your host. Never prunes.
set -uo pipefail
cd "$(dirname "$0")"
step() { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }
rec() { printf "%s='%s'\n" "$1" "$2" >> results.txt; }
for img in nginx:alpine alpine:latest; do
  docker image inspect $img >/dev/null 2>&1 || { docker pull -q $img >/dev/null && touch ".pulled-${img%%:*}"; }
done
./cleanup.sh --keep-image >/dev/null 2>&1
docker image inspect pnf-router >/dev/null 2>&1 || docker build -q -t pnf-router -f router.Dockerfile . >/dev/null
docker network create --internal --subnet 10.77.0.0/24  pnf-lan >/dev/null
docker network create --internal --subnet 203.0.113.0/24 pnf-wan >/dev/null
docker network create --subnet 10.78.0.0/24 pnf-pub >/dev/null
W="-v $PWD/conf/web.conf:/etc/nginx/conf.d/default.conf:ro"
docker run -d --name pnf-router --hostname pnf-router --cap-add NET_ADMIN --sysctl net.ipv4.ip_forward=1 --network pnf-lan --ip 10.77.0.2 pnf-router >/dev/null
docker network connect --ip 203.0.113.2 pnf-wan pnf-router
docker run -d --name pnf-proxy --hostname pnf-proxy --network pnf-lan --ip 10.77.0.3 -v "$PWD/conf/proxy.conf:/etc/nginx/conf.d/default.conf:ro" nginx:alpine >/dev/null
docker network connect --ip 203.0.113.3 pnf-wan pnf-proxy
docker run -d --name pnf-app    --hostname pnf-app    --cap-add NET_ADMIN --network pnf-lan --ip 10.77.0.20  $W nginx:alpine >/dev/null
docker run -d --name pnf-client --hostname pnf-client --cap-add NET_ADMIN --network pnf-lan --ip 10.77.0.10  $W nginx:alpine >/dev/null
docker run -d --name pnf-web    --hostname pnf-web                        --network pnf-wan --ip 203.0.113.80 $W nginx:alpine >/dev/null
docker run -d --name pnf-ext    --hostname pnf-ext    --cap-add NET_ADMIN --network pnf-wan --ip 203.0.113.50 $W nginx:alpine >/dev/null
sleep 1
LAN=$(docker exec pnf-router sh -c "ip -o -4 addr | awk '/ 10.77.0.2\//{print \$2}'")
WAN=$(docker exec pnf-router sh -c "ip -o -4 addr | awk '/ 203.0.113.2\//{print \$2}'")
c()   { docker exec pnf-client "$@"; }          # run a command on the LAN client
ext() { docker exec pnf-ext "$@"; }             # run a command on the internet host
: > results.txt
rec router_ifaces "lan=$LAN wan=$WAN"; rec iptables_version "$(docker exec pnf-router iptables -V)"

step "1. Reverse proxy: an internet host reaches the private app only through pnf-proxy"
r=$(ext curl -s -m 3 http://203.0.113.3/); echo "via proxy: $r"; rec rp_line "$r"
ext curl -s -m 3 http://10.77.0.20/ >/dev/null 2>&1; e=$?; echo "direct to 10.77.0.20: curl exit $e (no route to a private address)"; rec rp_direct_exit $e

step "2. Forward proxy: the LAN client has no route out, except through the proxy it chooses"
c curl -s -m 3 http://203.0.113.80/ >/dev/null 2>&1; e=$?; echo "without proxy: curl exit $e"; rec fp_noproxy_exit $e
r=$(c sh -c 'http_proxy=http://10.77.0.3:3128 curl -s -m 3 http://203.0.113.80/'); echo "http_proxy set: $r"; rec fp_line "$r"
q=$(c sh -c 'http_proxy=http://10.77.0.3:3128 curl -sv -m 3 -o /dev/null http://203.0.113.80/ 2>&1' | grep -m1 '^> GET' | sed 's/^> //; s/\r//'); echo "request line sent to the proxy: $q"; rec fp_reqline "$q"
r=$(c sh -c 'http_proxy=http://10.77.0.3:3128 curl -s -m 3 -w "%{http_code}" http://203.0.113.50/'); echo "not on the allow list: $r"; rec fp_blocked "$(echo "$r" | tail -1)"

step "3. Route through the router WITHOUT NAT: the reply has nowhere to go"
c ip route add default via 10.77.0.2
docker exec pnf-web ip route | sed 's/^/pnf-web route: /'
c curl -s -m 3 http://203.0.113.80/ >/dev/null 2>&1; e=$?; echo "client -> web: curl exit $e (28 = timed out)"; rec nonat_exit $e

step "4. Source NAT (MASQUERADE): the router rewrites the private source address to its own"
docker exec pnf-router iptables -t nat -A POSTROUTING -s 10.77.0.0/24 -o $WAN -j MASQUERADE
r=$(c curl -s -m 3 http://203.0.113.80/); echo "client -> web: $r"; rec masq_line "$r"
docker exec pnf-router iptables -t nat -L POSTROUTING -n -v -x | sed 's/^/  /'
rec masq_pkts "$(docker exec pnf-router iptables -t nat -L POSTROUTING -n -v -x | awk '/MASQUERADE/{print $1}')"

step "5. Destination NAT (port forwarding): 203.0.113.2:8080 -> pnf-app 10.77.0.20:80"
docker exec pnf-app ip route add default via 10.77.0.2
docker exec pnf-router iptables -t nat -A PREROUTING -i $WAN -p tcp --dport 8080 -j DNAT --to-destination 10.77.0.20:80
r=$(ext curl -s -m 3 http://203.0.113.2:8080/); echo "ext -> router:8080: $r"; rec dnat_line "$r"
docker exec pnf-router iptables -t nat -S PREROUTING | grep DNAT | sed 's/^/  /' 

step "6. NAT is not a firewall: give the internet host a route, and it walks straight in"
ext ip route add 10.77.0.0/24 via 203.0.113.2
r=$(ext curl -s -m 3 http://10.77.0.20/); echo "ext -> 10.77.0.20 directly: $r"; rec nofw_app "$r"
r=$(ext curl -s -m 3 http://10.77.0.10/); echo "ext -> 10.77.0.10 (the client!): $r"; rec nofw_client "$r"

step "7. Stateful firewall on the router: default DROP, allow replies, allow only what we choose"
docker exec pnf-router sh -c "
  iptables -P FORWARD DROP
  iptables -A FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
  iptables -A FORWARD -i $LAN -o $WAN -p tcp -d 203.0.113.80 --dport 80 -m conntrack --ctstate NEW -j ACCEPT
  iptables -A FORWARD -i $WAN -o $LAN -p tcp -d 10.77.0.20 --dport 80 -m conntrack --ctstate DNAT -j ACCEPT"
docker exec pnf-router iptables -S FORWARD | sed 's/^/  /'
ext curl -s -m 3 http://10.77.0.20/ >/dev/null 2>&1; e=$?; echo "ext -> 10.77.0.20 directly: curl exit $e"; rec fw_direct_exit $e
r=$(ext curl -s -m 3 http://203.0.113.2:8080/); echo "ext -> router:8080 (forwarded port): $r"; rec fw_dnat "$r"
r=$(c curl -s -m 3 http://203.0.113.80/); echo "client -> web (allowed egress, replies via ESTABLISHED): $r"; rec fw_out "$r"
c curl -s -m 3 http://203.0.113.50/ >/dev/null 2>&1; e=$?; echo "client -> 203.0.113.50 (not allowed egress): curl exit $e"; rec fw_egress_exit $e
d=$(docker exec pnf-router iptables -L FORWARD -n -v -x | awk 'NR==1{print $5}'); echo "packets dropped by the DROP policy: $d"; rec fw_policy_drops "$d"

step "8. Docker's own NAT: publish a port on 127.0.0.1 only"
docker run -d --name pnf-pub --hostname pnf-pub --network pnf-pub -p 127.0.0.1:8095:80 $W nginx:alpine >/dev/null; sleep 1
echo "docker port: $(docker port pnf-pub)"; rec pub_port "$(docker port pnf-pub)"
r=$(curl -s -m 3 http://127.0.0.1:8095/); echo "host -> 127.0.0.1:8095: $r"; rec pub_line "$r"
echo; echo "Next: ./verify.sh   then   ./cleanup.sh"
