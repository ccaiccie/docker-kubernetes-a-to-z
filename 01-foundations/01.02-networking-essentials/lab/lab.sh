#!/usr/bin/env bash
# Lesson 01.02 lab: a private two-container network. Creates: network nx-net, container nx-server (client is --rm).
set -uo pipefail
cd "$(dirname "$0")"
SUBNET="${SUBNET:-10.89.0.0/24}"
docker image inspect alpine >/dev/null 2>&1 || { docker pull -q alpine >/dev/null && touch .pulled-alpine; }
docker rm -f nx-server >/dev/null 2>&1; docker network rm nx-net >/dev/null 2>&1
printf '\033[1;34m=== 1. Create a private network %s ===\033[0m\n' "$SUBNET"
docker network create --subnet "$SUBNET" nx-net
docker network inspect nx-net --format 'subnet={{(index .IPAM.Config 0).Subnet}} gateway={{(index .IPAM.Config 0).Gateway}}'
printf '\n\033[1;34m=== 2. Start nx-server (ports 8080=200, 8081=404, 9000=TCP) ===\033[0m\n'
docker run -d --name nx-server --network nx-net -v "$PWD/server.sh:/server.sh:ro" alpine sh /server.sh
sleep 1
docker run --rm --name nx-client --network nx-net -v "$PWD/client.sh:/client.sh:ro" alpine sh /client.sh
printf '\n\033[1;34m=== 8. Listening sockets inside nx-server ===\033[0m\n'
docker exec nx-server netstat -ltn
echo; echo "Next: ./verify.sh   then   ./cleanup.sh"
