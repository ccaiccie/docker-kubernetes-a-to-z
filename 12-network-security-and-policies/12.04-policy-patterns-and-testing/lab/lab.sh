#!/usr/bin/env bash
# Lesson 12.04 lab: NetworkPolicy patterns and testing. Rollout order (deny first vs allow first,
# measured with a request every half second), a typo'd selector that silently protects nothing and
# a lint that catches it, what happens to an already-open connection, and connectivity tests as code.
# Creates the kind cluster "np4" (1 control plane + 1 worker). No ports published.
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
# fetch POD URL -> ok | blocked | refused | dns | other   (namespace shop, container c)
fetch() { local out; out=$(k -n shop exec "$1" -c c -- sh -c "timeout 25 wget -T 3 -q -O- '$2' 2>&1 | head -c 300" 2>&1 || true)
  if echo "$out" | grep -q 'Welcome to nginx'; then echo ok
  elif echo "$out" | grep -qi 'timed out'; then echo blocked
  elif echo "$out" | grep -qi 'refused'; then echo refused
  elif echo "$out" | grep -qi 'bad address'; then echo dns
  else echo "other: $(echo "$out" | tr '\n' ' ' | head -c 60)"; fi; }
settle() { sleep 4; }
# probe: 24 requests frontend -> web, one every ~0.5 s (1 s timeout), into $W/$1.txt, in the background
probe() { k -n shop exec frontend -c c -- sh -c 'for i in $(seq 24); do if wget -T 1 -q -O /dev/null http://web; then echo ok; else echo fail; fi; sleep 0.5; done' > "$W/$1.txt" 2>&1 & PROBE=$!; }
fails() { grep -c '^fail' "$W/$1.txt" || true; }
nopol() { k -n shop delete networkpolicy --all >/dev/null; settle; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name np4 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name np4 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name np4 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
k apply -f "$K8S/app.yaml" >/dev/null
for _ in $(seq 30); do k -n shop get sa default >/dev/null 2>&1 && break; sleep 1; done
k apply -f "$K8S/app.yaml" >/dev/null
k -n shop rollout status deploy/web --timeout=180s >/dev/null
k -n shop wait --for=condition=Ready pod/frontend pod/intruder pod/streamer pod/listener --timeout=120s >/dev/null

step "0. No policy"
rec open_frontend "$(fetch frontend http://web)"
rec open_intruder "$(fetch intruder http://web)"

step "1. Rollout: default deny first, allow 4 s later"
probe deny-first; sleep 2
k apply -f "$K8S/web-default-deny.yaml" >/dev/null; sleep 4
k apply -f "$K8S/web-allow-frontend.yaml" >/dev/null; wait $PROBE || true
rec deny_first_failed "$(fails deny-first)"
rec deny_first_last "$(tail -1 "$W/deny-first.txt")"
nopol

step "2. Rollout: allow first, default deny 4 s later"
probe allow-first; sleep 2
k apply -f "$K8S/web-allow-frontend.yaml" >/dev/null; sleep 4
k apply -f "$K8S/web-default-deny.yaml" >/dev/null; wait $PROBE || true
rec allow_first_failed "$(fails allow-first)"
rec allow_first_intruder "$(fetch intruder http://web)"
nopol

step "3. A typo in a selector"
k apply -f "$K8S/web-typo.yaml" >/dev/null; settle
rec typo_accepted "$(k -n shop get networkpolicy web-isolate-typo -o name | sed 's#.*/##')"
rec typo_intruder "$(fetch intruder http://web)"
"$LAB/lint-policies.sh" shop | cat > "$W/lint-typo.txt"
rec typo_lint "$(grep '^policy web-isolate-typo' "$W/lint-typo.txt")"
rec typo_lint_unselected "$(grep '^not selected' "$W/lint-typo.txt" | sed 's/^not selected by any policy: //' | tr ',' '\n' | sed 's/-[a-z0-9]*-[a-z0-9]*$/-*/' | sort -u | paste -sd,)"
nopol

step "4. An already-open connection"
SIP=$(k -n shop get pod streamer -o jsonpath='{.status.podIP}')
k -n shop exec listener -c c -- sh -c "nohup nc $SIP 9000 > /tmp/stream.txt 2>&1 &" >/dev/null
sleep 4
C0=$(k -n shop exec listener -c c -- sh -c 'wc -l < /tmp/stream.txt')
rec stream_before "$( [ "$C0" -gt 0 ] && echo flowing || echo stalled)"
rec stream_new_before "$(fetch frontend http://$SIP)"
k apply -f "$K8S/streamer-deny.yaml" >/dev/null; settle
C1=$(k -n shop exec listener -c c -- sh -c 'wc -l < /tmp/stream.txt'); sleep 5
C2=$(k -n shop exec listener -c c -- sh -c 'wc -l < /tmp/stream.txt')
rec stream_after_deny "$( [ "$C2" -gt "$C1" ] && echo flowing || echo stalled)"
rec stream_new_after "$(fetch frontend http://$SIP)"
nopol

step "5. Connectivity tests as code"
k apply -f "$K8S/web-default-deny.yaml" -f "$K8S/web-allow-frontend.yaml" >/dev/null; settle
rec tests_good "$("$LAB/test-policies.sh" | tail -1)"
k -n shop delete networkpolicy web-allow-frontend >/dev/null; settle
"$LAB/test-policies.sh" | cat > "$W/tests-broken.txt" || true
rec tests_broken "$(tail -1 "$W/tests-broken.txt")"
rec tests_broken_fail "$(grep '^FAIL' "$W/tests-broken.txt" | sed 's/  */ /g')"
"$LAB/lint-policies.sh" shop | cat > "$W/lint-final.txt"
rec lint_default_deny "$(grep '^policy default-deny-ingress' "$W/lint-final.txt")"

echo; echo "results in $OUT"
