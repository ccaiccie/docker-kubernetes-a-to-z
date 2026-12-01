#!/usr/bin/env bash
# Lesson 08.02 lab: look inside a kind cluster at every control-plane and node component,
# then stop the scheduler, the controller manager and a kubelet to see what each one does.
# Creates the kind cluster "arch" (2 nodes) with its own kubeconfig in work/. No ports published.
# Needs: docker, kind, kubectl on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt
export KUBECONFIG=$W/kubeconfig
CLUSTER=arch; CP=arch-control-plane; WK=arch-worker
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
now() { date +%s.%N; }
secs() { printf '%.1f' "$(echo "$2 - $1" | bc)"; }
cnt() { k get pods -l app=arch-web --no-headers 2>/dev/null | grep -c "$1" || true; }
etcdctl() { k -n kube-system exec etcd-$CP -- etcdctl --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt --cert=/etc/kubernetes/pki/etcd/server.crt --key=/etc/kubernetes/pki/etcd/server.key "$@"; }
stop_static() { dk exec $CP sh -c "mkdir -p /etc/kubernetes/stopped && mv /etc/kubernetes/manifests/$1.yaml /etc/kubernetes/stopped/"; }
start_static() { dk exec $CP sh -c "mv /etc/kubernetes/stopped/$1.yaml /etc/kubernetes/manifests/"; }
running_cp() { dk exec $CP crictl ps --name "$1" --state running -q 2>/dev/null | wc -l; }

for img in nginx:alpine "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
kd create cluster --name "$CLUSTER" --image "$NODE_IMAGE" --config "$LAB/k8s/kind.yaml" --kubeconfig "$KUBECONFIG" --wait 180s >/dev/null 2>&1
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
kd load docker-image nginx:alpine --name "$CLUSTER" >/dev/null 2>&1

step "1. Nodes are containers; components are containers too"
rec node_containers "$(dk ps --filter label=io.x-k8s.kind.cluster=$CLUSTER --format '{{.Names}}' | sort | paste -sd, -)"
rec cp_containers "$(dk exec $CP crictl ps --state running -o json | jq -r '[.containers[].metadata.name] | sort | unique | join(",")')"
rec worker_containers "$(dk exec $WK crictl ps --state running -o json | jq -r '[.containers[].metadata.name] | sort | unique | join(",")')"
rec runtime "$(dk exec $CP crictl version | awk '/RuntimeName|RuntimeVersion/{print $2}' | paste -sd' ' -)"

step "2. Static pods and the kubelet"
rec static_manifests "$(dk exec $CP ls /etc/kubernetes/manifests | paste -sd, -)"
rec kubelet_cp "$(dk exec $CP systemctl is-active kubelet)"
rec kubelet_worker "$(dk exec $WK systemctl is-active kubelet)"
rec kubelet_is_container "$(dk exec $CP crictl ps -q --name kubelet | wc -l)"

step "3. The API server is the front door"
rec api_version "$(k get --raw /version | jq -r .gitVersion)"
rec api_readyz "$(k get --raw /readyz)"
rec kubectl_request "$(k get pods -v=6 2>&1 | grep -o -m1 'verb="GET" url="https://127.0.0.1:[0-9]*/api/v1/namespaces/default/pods[^"]*" status="[^"]*"' | sed 's/127.0.0.1:[0-9]*/127.0.0.1:<port>/')"

step "4. etcd stores the state"
k apply -f "$LAB/k8s/web.yaml" >/dev/null; k rollout status deploy/arch-web --timeout=120s >/dev/null
rec etcd_deployment_key "$(etcdctl get /registry/deployments/default/arch-web --keys-only | grep -c . || true)"
rec etcd_pod_keys "$(etcdctl get /registry/pods/default/ --prefix --keys-only | grep -c arch-web || true)"
rec etcd_total_keys "$(etcdctl get / --prefix --keys-only | grep -c . || true)"
rec etcd_value_is_protobuf "$(etcdctl get /registry/deployments/default/arch-web --print-value-only | head -c 4 | od -An -c | tr -d ' \n')"

step "5. The scheduler picks nodes"
rec scheduled_events "$(k get events --field-selector reason=Scheduled -o jsonpath='{range .items[*]}{.message}{"\n"}{end}' | grep -c 'Successfully assigned default/arch-web' || true)"
stop_static kube-scheduler
for _ in $(seq 120); do [ "$(running_cp kube-scheduler)" = 0 ] && break; sleep 0.5; done
rec scheduler_running "$(running_cp kube-scheduler)"
k scale deploy/arch-web --replicas=4 >/dev/null; sleep 10
rec pending_without_scheduler "$(cnt Pending)"
rec pending_node_name "$(k get pods -l app=arch-web --field-selector=status.phase=Pending -o jsonpath='{.items[0].spec.nodeName}')"
s=$(now); start_static kube-scheduler
for _ in $(seq 240); do [ "$(cnt Running)" = 4 ] && break; sleep 0.5; done; e=$(now)
rec scheduled_after_restore_s "$(secs "$s" "$e")"
rec running_after_scheduler_back "$(cnt Running)"
k scale deploy/arch-web --replicas=2 >/dev/null
for _ in $(seq 120); do [ "$(k get pods -l app=arch-web --no-headers | wc -l)" = 2 ] && break; sleep 0.5; done

step "6. The controller manager keeps desired state"
stop_static kube-controller-manager
for _ in $(seq 120); do [ "$(running_cp kube-controller-manager)" = 0 ] && break; sleep 0.5; done
rec controller_manager_running "$(running_cp kube-controller-manager)"
k delete pod "$(k get pods -l app=arch-web -o jsonpath='{.items[0].metadata.name}')" >/dev/null
sleep 10
rec pods_10s_after_delete_without_cm "$(k get pods -l app=arch-web --no-headers | wc -l)"
rec deployment_desired "$(k get deploy arch-web -o jsonpath='{.spec.replicas}')"
s=$(now); start_static kube-controller-manager
for _ in $(seq 240); do [ "$(cnt Running)" = 2 ] && break; sleep 0.5; done; e=$(now)
rec replaced_after_cm_back_s "$(secs "$s" "$e")"
rec pods_after_cm_back "$(cnt Running)"

step "7. kube-proxy turns a Service into packet rules"
rec proxy_mode "$(k -n kube-system get cm kube-proxy -o jsonpath='{.data.config\.conf}' | awk '/^mode:/{print $2}')"
rec service_rules_on_worker "$( (dk exec $WK iptables-save 2>/dev/null; dk exec $WK nft list ruleset 2>/dev/null) | grep -c 'default/arch-web' || true)"
rec service_answers "$(dk exec $WK sh -c "curl -s -o /dev/null -w '%{http_code}' http://$(k get svc arch-web -o jsonpath='{.spec.clusterIP}')/")"

step "8. A node without its kubelet"
dk exec $WK systemctl stop kubelet
s=$(now)
for _ in $(seq 300); do [ "$(k get node $WK -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')" != True ] && break; sleep 0.5; done; e=$(now)
rec node_status_without_kubelet "$(k get node $WK -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')"
rec notready_after_s "$(secs "$s" "$e")"
rec containers_still_running "$(dk exec $WK crictl ps --name web --state running -q | wc -l)"
POD_IP=$(k get pods -l app=arch-web -o jsonpath='{.items[0].status.podIP}')
rec pod_still_serves "$(dk exec $WK sh -c "curl -s -o /dev/null -w '%{http_code}' http://$POD_IP/")"
dk exec $WK systemctl start kubelet
for _ in $(seq 240); do [ "$(k get node $WK -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')" = True ] && break; sleep 0.5; done
rec node_after_kubelet_back "$(k get node $WK -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')"

echo
echo "Results saved to $OUT. Run ./verify.sh next. The cluster is still running:"
echo "   export KUBECONFIG=$KUBECONFIG; kubectl get pods -A -o wide"
echo "Run ./cleanup.sh to delete it."
