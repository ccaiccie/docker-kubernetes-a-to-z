#!/usr/bin/env bash
# Lesson 02.02 lab: container states, signals, exit codes, restart policies, limits, OOM, health, events.
# Creates ONLY containers named lc-*; pulls alpine only if missing (remembered in .pulled-alpine).
set -uo pipefail
cd "$(dirname "$0")"
step() { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }
status() { local o; o=$(docker inspect -f '{{.State.Status}}' "$1" 2>/dev/null) && echo "$o" || echo "(gone)"; }
docker rm -f $(docker ps -aq --filter name=^lc-) >/dev/null 2>&1 || true
if ! docker image inspect alpine >/dev/null 2>&1; then docker pull -q alpine && touch .pulled-alpine; fi
: > results.txt

step "1. States: create -> start -> pause -> unpause -> stop -> rm"
docker create --name lc-states alpine sleep 300 >/dev/null; echo "after create : $(status lc-states)"
docker start lc-states >/dev/null;                          echo "after start  : $(status lc-states)"
docker pause lc-states >/dev/null;                          echo "after pause  : $(status lc-states)"
docker exec lc-states true 2>&1 | sed 's/^/  exec while paused -> /'
docker unpause lc-states >/dev/null;                        echo "after unpause: $(status lc-states)"
docker stop -t 1 lc-states >/dev/null;                      echo "after stop   : $(status lc-states)"
docker rm lc-states >/dev/null;                             echo "after rm     : $(status lc-states)"

step "2. Exit codes: app code 3, 127 (not found), 126 (cannot invoke)"
docker run --name lc-exit3 alpine sh -c 'exit 3';   c=$?; echo "app exit           -> $c"; echo "exit_app=$c" >> results.txt
docker run --rm alpine nosuchcmd 2>/dev/null;       c=$?; echo "command not found  -> $c"; echo "exit_notfound=$c" >> results.txt
docker run --rm alpine /etc 2>/dev/null;            c=$?; echo "cannot be invoked  -> $c"; echo "exit_noinvoke=$c" >> results.txt

step "3. The PID 1 trap: docker stop on 'sleep' without and with --init"
for mode in plain init; do
  flag=""; [ "$mode" = init ] && flag="--init"
  docker run -d $flag --name lc-$mode alpine sleep 300 >/dev/null; sleep 1
  s=$(date +%s%N); docker stop lc-$mode >/dev/null; e=$(date +%s%N)
  ms=$(( (e - s) / 1000000 )); code=$(docker inspect -f '{{.State.ExitCode}}' lc-$mode)
  printf '%-6s stop took %5d ms, exit code %s\n' "$mode" "$ms" "$code"
  echo "stop_${mode}_ms=$ms" >> results.txt; echo "stop_${mode}_exit=$code" >> results.txt
done

step "4. OOM: 16 MiB limit, no swap, a process that grows forever"
since=$(date +%s)
docker run --name lc-oom -m 16m --memory-swap 16m alpine tail /dev/zero; c=$?
sleep 1
ev=$(docker events --since "$since" --until "$(( $(date +%s) + 1 ))" --filter container=lc-oom --filter event=oom --format '{{.Action}}' | head -1)
echo "exit code $c, $(docker inspect -f 'OOMKilled={{.State.OOMKilled}}' lc-oom), oom event: ${ev:-none recorded}"
echo "(exit 137 is reliable; OOMKilled/oom event can occasionally be missed, as shown in the video)"
echo "oom_exit=$c" >> results.txt; echo "oom_killed=$(docker inspect -f '{{.State.OOMKilled}}' lc-oom)" >> results.txt

step "5. Restart policy on-failure:3 on a container that always exits 1"
docker run -d --name lc-restart --restart on-failure:3 alpine sh -c 'exit 1' >/dev/null
for i in $(seq 20); do [ "$(docker inspect -f '{{.RestartCount}}' lc-restart)" = 3 ] && [ "$(status lc-restart)" = exited ] && break; sleep 1; done
docker inspect -f 'RestartCount={{.RestartCount}} Status={{.State.Status}} ExitCode={{.State.ExitCode}}' lc-restart
echo "restart_count=$(docker inspect -f '{{.RestartCount}}' lc-restart)" >> results.txt

step "6. Limits: 64 MiB + 0.5 CPU, then raise memory live with docker update"
docker run -d --name lc-limits -m 64m --cpus 0.5 alpine sleep 300 >/dev/null
docker inspect -f 'Memory={{.HostConfig.Memory}} bytes  NanoCpus={{.HostConfig.NanoCpus}}' lc-limits
docker update -m 128m --memory-swap 128m lc-limits >/dev/null
docker inspect -f 'after update: Memory={{.HostConfig.Memory}} bytes' lc-limits
echo "limits_mem_after=$(docker inspect -f '{{.HostConfig.Memory}}' lc-limits)" >> results.txt
docker stats --no-stream --format 'table {{.Name}}\t{{.CPUPerc}}\t{{.MemUsage}}\t{{.PIDs}}' lc-limits

step "7. Health check: fails until /tmp/ok exists"
docker run -d --name lc-health --health-cmd 'test -f /tmp/ok' --health-interval 2s --health-retries 2 \
  --health-start-period 1s alpine sleep 300 >/dev/null
echo "right away   : $(docker inspect -f '{{.State.Health.Status}}' lc-health)"
sleep 7;  echo "after ~7s    : $(docker inspect -f '{{.State.Health.Status}}' lc-health)"
docker exec lc-health touch /tmp/ok
sleep 4;  echo "after touch  : $(docker inspect -f '{{.State.Health.Status}}' lc-health)"
echo "health_final=$(docker inspect -f '{{.State.Health.Status}}' lc-health)" >> results.txt

step "8. docker wait + the matching 'die' event"
since=$(date +%s)
docker run -d --name lc-job alpine sh -c 'sleep 2; exit 42' >/dev/null
echo "docker wait printed: $(docker wait lc-job)"
docker events --since "$since" --until "$(( $(date +%s) + 1 ))" --filter container=lc-job --filter event=die \
  --format '{{.Action}} exitCode={{index .Actor.Attributes "exitCode"}}'
echo "wait_exit=$(docker inspect -f '{{.State.ExitCode}}' lc-job)" >> results.txt

echo; echo "Results saved to results.txt.  Next: ./verify.sh   then   ./cleanup.sh"
