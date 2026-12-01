#!/usr/bin/env bash
# Lesson 08.01 lab: the same app run by hand with Docker, then by Kubernetes (kind).
# Creates containers why-hand-*, images why-app:v1/v2 (label course.lab=why) and a kind
# cluster "why" (3 nodes). Uses its own kubeconfig in work/, never ~/.kube/config.
# Needs: docker, kind, kubectl on PATH. Publishes 127.0.0.1:8181-8183 in step 1 only.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt
export KUBECONFIG=$W/kubeconfig
CLUSTER=why
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl curl; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
now() { date +%s.%N; }
secs() { printf '%.1f' "$(echo "$2 - $1" | bc)"; }
ready() { k get deploy why-app -o jsonpath='{.status.readyReplicas}' 2>/dev/null || echo 0; }
ask() { k exec why-client -- wget -q -T 2 -O- http://why-app/ 2>/dev/null || echo FAIL; }

for img in golang:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk build -q --label course.lab=why --build-arg VERSION=v1 -t why-app:v1 "$LAB/app" >/dev/null
dk build -q --label course.lab=why --build-arg VERSION=v2 -t why-app:v2 "$LAB/app" >/dev/null

step "1. By hand: three containers and nothing watching them"
for i in 1 2 3; do dk run -d --name why-hand-$i -p 127.0.0.1:818$i:8080 why-app:v1 >/dev/null; done
sleep 1
rec hand_answering_before "$(for i in 1 2 3; do curl -s -m 2 http://127.0.0.1:818$i/ >/dev/null && echo ok; done | grep -c ok)"
curl -s -m 2 http://127.0.0.1:8182/crash >/dev/null 2>&1 || true
sleep 10
rec hand_running_10s_after_crash "$(dk ps --filter name=why-hand- --format '{{.Names}}' | wc -l)"
rec hand_answering_after "$(for i in 1 2 3; do curl -s -m 2 http://127.0.0.1:818$i/ >/dev/null && echo ok; done | grep -c ok)"
rec hand_crashed_exit_code "$(dk inspect -f '{{.State.ExitCode}}' why-hand-2)"
for i in 1 2 3; do dk rm -f why-hand-$i >/dev/null; done

step "2. A Kubernetes cluster: kind, three nodes"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
s=$(now); kd create cluster --name "$CLUSTER" --image "$NODE_IMAGE" --config "$LAB/k8s/kind.yaml" --kubeconfig "$KUBECONFIG" --wait 180s >/dev/null 2>&1; e=$(now)
rec cluster_create_s "$(secs "$s" "$e")"
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
rec nodes "$(k get nodes --no-headers | awk '{print $1":"$2}' | sort | paste -sd, -)"
rec k8s_version "$(k version -o json | jq -r .serverVersion.gitVersion)"
kd load docker-image why-app:v1 why-app:v2 alpine:latest --name "$CLUSTER" >/dev/null 2>&1

step "3. Declare the app once"
s=$(now); k apply -f "$LAB/k8s/app.yaml" >/dev/null
k rollout status deploy/why-app --timeout=120s >/dev/null; k wait --for=condition=Ready pod/why-client --timeout=60s >/dev/null; e=$(now)
rec apply_to_ready_s "$(secs "$s" "$e")"
rec replicas_ready "$(ready)"
rec pod_nodes "$(k get pods -l app=why-app -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | sort | uniq -c | awk '{print $2"="$1}' | paste -sd, -)"
rec distinct_pods_answering_30 "$(for _ in $(seq 30); do ask; done | grep -o 'pod [a-z0-9-]*' | sort -u | wc -l)"

step "4. Self-healing: a deleted pod and a crashed process"
live() { k get pods -l app=why-app -o json | jq -r '[.items[] | select(.metadata.deletionTimestamp==null)] | .[].metadata.name'; }
VICTIM=$(live | head -1)
s=$(now); k delete pod "$VICTIM" --wait=false >/dev/null
sleep 0.5; for _ in $(seq 120); do [ "$(ready)" = 3 ] && [ "$(live | grep -vc "^$VICTIM$")" = 3 ] && break; sleep 0.25; done; e=$(now)
rec deleted_pod_replaced_s "$(secs "$s" "$e")"
k wait --for=delete pod/"$VICTIM" --timeout=60s >/dev/null 2>&1 || true
rec victim_gone "$(k get pod "$VICTIM" >/dev/null 2>&1 && echo still-there || echo yes)"
POD=$(live | head -1)
s=$(now); k exec why-client -- wget -q -T 2 -O- "http://$(k get pod "$POD" -o jsonpath='{.status.podIP}'):8080/crash" >/dev/null 2>&1 || true
sleep 1; for _ in $(seq 120); do [ "$(k get pod "$POD" -o jsonpath='{.status.containerStatuses[0].ready}')" = true ] && break; sleep 0.25; done; e=$(now)
rec crashed_container_restarts "$(k get pod "$POD" -o jsonpath='{.status.containerStatuses[0].restartCount}')"
rec crashed_container_back_s "$(secs "$s" "$e")"
rec crash_last_exit_code "$(k get pod "$POD" -o jsonpath='{.status.containerStatuses[0].lastState.terminated.exitCode}')"

step "5. Scaling: change one number"
s=$(now); k scale deploy/why-app --replicas=6 >/dev/null
for _ in $(seq 120); do [ "$(ready)" = 6 ] && break; sleep 0.25; done; e=$(now)
rec scale_to_6_s "$(secs "$s" "$e")"
k scale deploy/why-app --replicas=3 >/dev/null
for _ in $(seq 120); do [ "$(k get pods -l app=why-app --no-headers 2>/dev/null | wc -l)" = 3 ] && break; sleep 0.5; done
rec back_to_3 "$(k get pods -l app=why-app --no-headers | wc -l)"

step "6. A rolling update under constant traffic"
k exec why-client -- sh -c 'for i in $(seq 250); do if r=$(wget -q -T 2 -O- http://why-app/ 2>/dev/null); then echo "$r" | cut -d" " -f2; else echo FAIL; fi; sleep 0.1; done' > "$W/traffic.txt" &
TRAFFIC=$!; sleep 2
s=$(now); k set image deploy/why-app app=why-app:v2 >/dev/null; k rollout status deploy/why-app --timeout=180s >/dev/null; e=$(now)
wait $TRAFFIC || true
rec rollout_s "$(secs "$s" "$e")"
rec traffic_requests "$(grep -c . "$W/traffic.txt")"
rec traffic_failed "$(grep -c FAIL "$W/traffic.txt" || true)"
rec traffic_versions "$(grep -v FAIL "$W/traffic.txt" | sort | uniq -c | awk '{print $2"="$1}' | paste -sd, -)"
rec all_pods_v2 "$(for _ in $(seq 12); do ask; done | grep -c 'why-app v2')"

step "7. A whole node fails"
VNODE=$(k get pods -l app=why-app -o jsonpath='{.items[0].spec.nodeName}')
rec failed_node "$VNODE"
rec pods_on_failed_node_before "$(k get pods -l app=why-app -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | grep -c "^$VNODE$")"
s=$(now); dk stop "$VNODE" >/dev/null
for _ in $(seq 300); do [ "$(k get node "$VNODE" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')" != True ] && break; sleep 0.5; done; e=$(now)
rec node_notready_after_s "$(secs "$s" "$e")"
for _ in $(seq 600); do
  n=$(k get pods -l app=why-app -o jsonpath='{range .items[?(@.status.phase=="Running")]}{.spec.nodeName}{" "}{.metadata.deletionTimestamp}{"\n"}{end}' | awk -v v="$VNODE" '$1!=v && $2==""' | wc -l)
  [ "$n" -ge 3 ] && [ "$(ready)" -ge 3 ] && break; sleep 0.5; done; e2=$(now)
rec replaced_on_healthy_nodes_after_s "$(secs "$s" "$e2")"
rec ready_after_node_failure "$(ready)"
rec answers_after_node_failure "$(for _ in $(seq 12); do ask; done | grep -c 'why-app v2')"
dk start "$VNODE" >/dev/null
for _ in $(seq 240); do [ "$(k get node "$VNODE" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')" = True ] && break; sleep 0.5; done
rec node_back "$(k get node "$VNODE" --no-headers | awk '{print $2}')"

echo
echo "Results saved to $OUT. Run ./verify.sh next. The cluster is still running:"
echo "   export KUBECONFIG=$KUBECONFIG; kubectl get pods -o wide"
echo "Run ./cleanup.sh to delete it."
