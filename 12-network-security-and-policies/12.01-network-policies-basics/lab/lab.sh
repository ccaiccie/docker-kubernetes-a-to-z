#!/usr/bin/env bash
# Lesson 12.01 lab: NetworkPolicy basics. Default allow, isolating a pod for ingress, an allow rule by
# pod label and port, additive policies, the node's own traffic (probes), egress left open, policies
# following labels, and which component enforces them in kind.
# Creates the kind cluster "np1" (1 control plane + 1 worker). No ports published.
# Needs: docker, kind, kubectl, jq on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
# from POD fetch URL -> ok | refused | blocked (timed out) | dns
fetch() { local out; out=$(k exec "$1" -- sh -c "wget -T 3 -q -O- '$2' 2>&1 | head -c 300" 2>&1 || true)
  if echo "$out" | grep -q 'Welcome to nginx'; then echo ok
  elif echo "$out" | grep -qi 'timed out'; then echo blocked
  elif echo "$out" | grep -qi 'refused'; then echo refused
  elif echo "$out" | grep -qi 'bad address'; then echo dns
  else echo "other: $(echo "$out" | tr '\n' ' ' | head -c 60)"; fi; }
settle() { sleep 4; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name np1 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name np1 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name np1 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
for _ in $(seq 30); do k get sa default >/dev/null 2>&1 && break; sleep 1; done
k apply -f "$K8S/app.yaml" >/dev/null
k rollout status deploy/web --timeout=120s >/dev/null; k wait --for=condition=Ready pod/api pod/client pod/intruder --timeout=120s >/dev/null
WEBPOD=$(k get pods -l app=web -o jsonpath='{.items[0].metadata.name}')

step "1. Default: everything allowed"
rec policies_at_start "$(k get networkpolicy -A --no-headers 2>/dev/null | wc -l)"
rec start_client_web "$(fetch client http://web)"
rec start_intruder_web "$(fetch intruder http://web)"
rec start_intruder_api "$(fetch intruder http://api)"
rec enforcer "$(k -n kube-system get ds -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' | grep -x kindnet)"

step "2. Isolate web for ingress"
k apply -f "$K8S/web-isolate.yaml" >/dev/null; settle
rec iso_client_web "$(fetch client http://web)"
rec iso_intruder_web "$(fetch intruder http://web)"
rec iso_intruder_api "$(fetch intruder http://api)"
rec iso_web_still_ready "$(k get pod "$WEBPOD" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')"
sleep 10; rec iso_web_ready_after_10s "$(k get pod "$WEBPOD" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status} restarts=')$(k get pod "$WEBPOD" -o jsonpath='{.status.containerStatuses[0].restartCount}')"
rec iso_web_egress "$(fetch "$WEBPOD" http://api)"

step "3. Allow the client, by label and port"
k apply -f "$K8S/web-allow-client.yaml" >/dev/null; settle
rec allow_client_web "$(fetch client http://web)"
rec allow_intruder_web "$(fetch intruder http://web)"
WIP=$(k get pod "$WEBPOD" -o jsonpath='{.status.podIP}')
rec allow_client_podip "$(fetch client http://$WIP)"
rec allow_intruder_podip "$(fetch intruder http://$WIP)"

step "4. Policies add up"
k apply -f "$K8S/web-allow-intruder.yaml" >/dev/null; settle
rec add_intruder_web "$(fetch intruder http://web)"
rec add_client_web "$(fetch client http://web)"
rec add_policies "$(k get networkpolicy -o name | sed 's#.*/##' | sort | paste -sd,)"
k delete -f "$K8S/web-allow-intruder.yaml" >/dev/null; settle
rec removed_intruder_web "$(fetch intruder http://web)"

step "5. Policies follow labels"
k label pod intruder app=client --overwrite >/dev/null
T0=$(date +%s); R=blocked; for _ in $(seq 20); do R=$(fetch intruder http://web); [ "$R" = ok ] && break; done
rec relabel_intruder_web "$R"
rec relabel_seconds "$(( $(date +%s) - T0 ))"
k label pod intruder app=intruder --overwrite >/dev/null; settle
rec relabel_back "$(fetch intruder http://web)"

step "6. Removing the policies"
k delete networkpolicy --all >/dev/null; settle
rec open_again "$(fetch intruder http://web)"

echo; echo "results in $OUT"
