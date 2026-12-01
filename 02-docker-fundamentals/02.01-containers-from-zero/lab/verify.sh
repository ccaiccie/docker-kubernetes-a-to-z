#!/usr/bin/env bash
# Checks the state lab.sh should leave behind. Prints PASS/FAIL per check.
set -uo pipefail
HOST_PORT="${HOST_PORT:-8080}"
pass=0; fail=0
check() { if eval "$2" >/dev/null 2>&1; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }

check "daemon reachable (docker version shows a Server)"        'docker version --format "{{.Server.Version}}" | grep -q .'
check "hello-world container exists and exited with code 0"      '[ "$(docker inspect -f "{{.State.Status}} {{.State.ExitCode}}" hello)" = "exited 0" ]'
check "web container is running"                                  '[ "$(docker inspect -f "{{.State.Running}}" web)" = "true" ]'
check "web publishes container port 80 on host port $HOST_PORT"   'docker port web 80/tcp | grep -q ":$HOST_PORT$"'
check "nginx answers on localhost:$HOST_PORT"                     'curl -sf "http://localhost:$HOST_PORT" | grep -q "Welcome to nginx"'
check "fresh web container serves the DEFAULT page (custom gone)" '! curl -s "http://localhost:$HOST_PORT" | grep -q "Hello from my container"'
check "nginx is PID 1 inside the container (PID namespace)"       'docker exec web ps -o pid,args | awk "\$1==1" | grep -q "nginx: master"'
check "container hostname differs from host (UTS namespace)"      '[ "$(docker exec web hostname)" != "$(hostname)" ]'
echo; echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
