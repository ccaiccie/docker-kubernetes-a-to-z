#!/usr/bin/env bash
# Lesson 02.01 lab: run, inspect, break and clean up your first containers.
# Creates ONLY: containers "hello" and "web"; images hello-world and nginx:alpine.
set -euo pipefail
HOST_PORT="${HOST_PORT:-8080}"
step() { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }

step "1. Can the client reach the daemon? (expect Client AND Server sections)"
docker version --format 'Client: {{.Client.Version}}   Server: {{.Server.Version}}'

step "2. hello-world, then find the exited container with ps -a"
docker rm -f hello >/dev/null 2>&1 || true
docker run --name hello hello-world
docker ps -a --filter name=^hello$ --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}'

step "3. Start nginx in the background, published on host port $HOST_PORT"
docker rm -f web >/dev/null 2>&1 || true
docker run -d --name web -p "$HOST_PORT:80" nginx:alpine
sleep 2

step "4. curl the default page"
curl -s "http://localhost:$HOST_PORT" | grep -o '<title>.*</title>'

step "5. Read the access log"
docker logs web 2>/dev/null | tail -n 3

step "6. Look inside: processes, hostname, then write a custom page"
docker exec web ps
echo "container hostname: $(docker exec web hostname)   host hostname: $(hostname)"
docker exec web sh -c 'echo "<h1>Hello from my container</h1>" > /usr/share/nginx/html/index.html'
curl -s "http://localhost:$HOST_PORT"

step "7. Containers are disposable: remove web, start a fresh one, check the page"
docker rm -f web >/dev/null
docker run -d --name web -p "$HOST_PORT:80" nginx:alpine >/dev/null
sleep 2
curl -s "http://localhost:$HOST_PORT" | grep -o '<title>.*</title>'
echo "-> back to the default page: the custom file lived in the removed container's writable layer"

step "8. Measure disk usage (cleanup is in ./cleanup.sh)"
docker system df
echo
echo "Next: ./verify.sh   then   ./cleanup.sh"
