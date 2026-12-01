#!/usr/bin/env bash
# Lesson 12.02 lab: ingress policies in depth. A default-deny namespace, allowing the same namespace,
# another namespace by its name label and a named port, the AND vs OR trap in "from" lists, ipBlock
# with except, and port ranges with endPort.
# Creates the kind cluster "np2" (1 control plane + 1 worker). No ports published.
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
# fetch NS/POD URL -> ok | blocked | refused | dns | other
fetch() { local out; out=$(k -n "${1%%/*}" exec "${1##*/}" -- sh -c "wget -T 3 -q -O- '$2' 2>&1 | head -c 300" 2>&1 || true)
  if echo "$out" | grep -q 'Welcome to nginx'; then echo ok
  elif echo "$out" | grep -qi 'timed out'; then echo blocked
  elif echo "$out" | grep -qi 'refused'; then echo refused
  elif echo "$out" | grep -qi 'bad address'; then echo dns
  else echo "other: $(echo "$out" | tr '\n' ' ' | head -c 60)"; fi; }
W80=http://web.prod.svc.cluster.local
W8080=http://web.prod.svc.cluster.local:8080
matrix() { echo "local=$(fetch prod/local-client $W80) dev-client=$(fetch dev/client $W80) dev-tester=$(fetch dev/tester $W80) scraper=$(fetch monitoring/scraper $W80)"; }
settle() { sleep 4; }
clean() { k -n prod get networkpolicy -o name | grep -v default-deny-ingress | xargs -r kubectl -n prod delete >/dev/null; settle; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name np2 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name np2 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name np2 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
k apply -f "$K8S/app.yaml" >/dev/null
for ns in prod dev monitoring; do for _ in $(seq 30); do k -n $ns get sa default >/dev/null 2>&1 && break; sleep 1; done; done
k apply -f "$K8S/app.yaml" >/dev/null
k -n prod rollout status deploy/web --timeout=180s >/dev/null
k -n prod wait --for=condition=Ready pod/local-client --timeout=120s >/dev/null
k -n dev wait --for=condition=Ready pod/client pod/tester --timeout=120s >/dev/null
k -n monitoring wait --for=condition=Ready pod/scraper --timeout=120s >/dev/null

step "0. Before any policy"
rec open_matrix "$(matrix)"
rec open_metrics_port "$(fetch monitoring/scraper $W8080)"
rec ns_name_label "$(k get ns monitoring -o jsonpath='{.metadata.labels.kubernetes\.io/metadata\.name}')"

step "1. Default deny for the whole namespace"
k apply -f "$K8S/default-deny.yaml" >/dev/null; settle
rec deny_matrix "$(matrix)"

step "2. Allow the same namespace"
k apply -f "$K8S/allow-same-namespace.yaml" >/dev/null; settle
rec same_ns_matrix "$(matrix)"
clean

step "3. Another namespace, by name, on a named port"
k apply -f "$K8S/allow-monitoring.yaml" >/dev/null; settle
rec mon_metrics "$(fetch monitoring/scraper $W8080)"
rec mon_http "$(fetch monitoring/scraper $W80)"
rec mon_dev_metrics "$(fetch dev/client $W8080)"
clean

step "4. AND vs OR in a from list"
k apply -f "$K8S/dev-and.yaml" >/dev/null; settle
rec and_matrix "$(matrix)"
k -n prod describe networkpolicy dev-testers 2>&1 | cat > "$W/describe-and.txt"
rec and_describe "$(grep -c '^ *From:' "$W/describe-and.txt") From block(s)"
k apply -f "$K8S/dev-or.yaml" >/dev/null; settle
rec or_matrix "$(matrix)"
k -n prod describe networkpolicy dev-testers 2>&1 | cat > "$W/describe-or.txt"
rec or_describe "$(grep -c '^ *From:' "$W/describe-or.txt") From block(s)"
clean

step "5. ipBlock with except"
TIP=$(k -n dev get pod tester -o jsonpath='{.status.podIP}')
CIDR=$(k get node np2-worker -o jsonpath='{.spec.podCIDR}' | cut -d. -f1-2).0.0/16
cat <<EOF | k apply -f - >/dev/null
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: pod-range-except-tester, namespace: prod}
spec:
  podSelector: {matchLabels: {app: web}}
  policyTypes: [Ingress]
  ingress:
    - from:
        - ipBlock: {cidr: $CIDR, except: [$TIP/32]}
EOF
settle
rec ipblock_cidr "$CIDR"
rec ipblock_matrix "$(matrix)"
clean

step "6. A port range with endPort"
cat <<'EOF' | k apply -f - >/dev/null
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: {name: monitoring-port-range, namespace: prod}
spec:
  podSelector: {matchLabels: {app: web}}
  policyTypes: [Ingress]
  ingress:
    - from: [{namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: monitoring}}}]
      ports: [{protocol: TCP, port: 80, endPort: 8080}]
EOF
settle
rec range_80 "$(fetch monitoring/scraper $W80)"
rec range_8080 "$(fetch monitoring/scraper $W8080)"
rec range_dev "$(fetch dev/client $W80)"
clean
rec final_policies "$(k -n prod get networkpolicy -o name | sed 's#.*/##' | paste -sd,)"

echo; echo "results in $OUT"
