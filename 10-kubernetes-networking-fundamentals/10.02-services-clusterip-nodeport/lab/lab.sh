#!/usr/bin/env bash
# Lesson 10.02 lab: Services. ClusterIP and its EndpointSlices, load spreading, a virtual IP that
# survives pod replacement, readiness and scaling, discovery by environment variables and DNS,
# a Service without a selector, and NodePort. Creates the kind cluster "svc" (3 nodes) and one
# container "svc-outside" on Docker's "kind" network. Publishes NodePort 30080 on 127.0.0.1:8192.
# Needs: docker, kind, kubectl, jq, python3, curl on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq python3 curl; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
in_cidr() { python3 -c 'import ipaddress,sys; print("yes" if ipaddress.ip_address(sys.argv[1]) in ipaddress.ip_network(sys.argv[2]) else "no")' "$1" "$2"; }
node_ip() { k get node "$1" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}'; }
pod_ips() { k get pods -l app=web --field-selector=status.phase=Running -o jsonpath='{.items[*].status.podIP}' | tr ' ' '\n' | sort | paste -sd,; }
slice_json() { k get endpointslices -l kubernetes.io/service-name=web -o json; }
slice_ips() { slice_json | jq -r '[.items[].endpoints[]? | select(.conditions.ready) | .addresses[0]] | sort | join(",")'; }
slice_n() { slice_json | jq '[.items[].endpoints[]?] | length'; }
# n requests to the Service from the client pod; prints "count podname" lines
hits() { k exec client -- sh -c "for i in \$(seq $1); do wget -q -T 2 -O- http://web/; done" | sort | uniq -c; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
# a busy machine can make kubeadm time out: try up to three times
for try in 1 2 3; do
  kd create cluster --name svc --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name svc >/dev/null 2>&1; sleep 5
done
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name svc >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
k apply -f "$K8S/early.yaml" >/dev/null; k wait --for=condition=Ready pod/early --timeout=120s >/dev/null
k apply -f "$K8S/web.yaml" >/dev/null
k rollout status deploy/web --timeout=180s >/dev/null; k wait --for=condition=Ready pod/client --timeout=120s >/dev/null
for _ in $(seq 30); do [ "$(slice_n)" = 3 ] && break; sleep 1; done

step "1. A ClusterIP Service and its EndpointSlices"
CIP=$(k get svc web -o jsonpath='{.spec.clusterIP}')
SVC_CIDR=$(dk exec svc-control-plane sh -c 'grep -o -- "--service-cluster-ip-range=[^ ]*" /etc/kubernetes/manifests/kube-apiserver.yaml' | cut -d= -f2)
rec svc_type "$(k get svc web -o jsonpath='{.spec.type}')"
rec cluster_ip_in_service_range "$(in_cidr "$CIP" "$SVC_CIDR") ($SVC_CIDR)"
rec svc_port_to_target "$(k get svc web -o jsonpath='{.spec.ports[0].port}->{.spec.ports[0].targetPort}')"
rec slices "$(slice_json | jq '.items | length')"
rec slice_managed_by "$(slice_json | jq -r '.items[0].metadata.labels["endpointslice.kubernetes.io/managed-by"]')"
rec slice_port "$(slice_json | jq -r '.items[0].ports[0] | "\(.name)/\(.port)"')"
rec slice_ready_endpoints "$(slice_json | jq '[.items[].endpoints[] | select(.conditions.ready)] | length')"
rec slice_ips_are_pod_ips "$( [ "$(slice_ips)" = "$(pod_ips)" ] && echo yes || echo no)"
rec cluster_ip_on_any_node_interface "$(for n in svc-control-plane svc-worker svc-worker2; do dk exec $n ip -o addr; done | grep -c " $CIP/" || true)"

step "2. One address, many pods"
H=$(hits 300); echo "$H" > "$W/hits-300.txt"
rec backends_hit "$(echo "$H" | grep -c web-)"
rec min_share_pct "$(echo "$H" | awk '{print $1}' | sort -n | head -1 | awk '{printf "%d", $1*100/300}')"
rec ping_cluster_ip "$(k exec client -- ping -c 2 -W 1 "$CIP" >/dev/null 2>&1 && echo replies || echo no-reply)"
OLD_PODS=$(pod_ips)
k rollout restart deploy/web >/dev/null; k rollout status deploy/web --timeout=180s >/dev/null
for _ in $(seq 30); do [ "$(slice_ips)" = "$(pod_ips)" ] && [ "$(slice_n)" = 3 ] && break; sleep 1; done
rec cluster_ip_after_restart "$( [ "$(k get svc web -o jsonpath='{.spec.clusterIP}')" = "$CIP" ] && echo unchanged || echo changed)"
rec pod_ips_after_restart "$(python3 -c 'import sys; a=set(sys.argv[1].split(",")); b=set(sys.argv[2].split(",")); print("all new" if not a&b else "some reused")' "$OLD_PODS" "$(pod_ips)")"
rec slice_follows_new_pods "$( [ "$(slice_ips)" = "$(pod_ips)" ] && echo yes || echo no)"

step "3. Readiness and scaling decide who gets traffic"
P1=$(k get pods -l app=web -o jsonpath='{.items[0].metadata.name}')
P1IP=$(k get pod "$P1" -o jsonpath='{.status.podIP}')
k exec "$P1" -- rm /usr/share/nginx/html/healthz
for _ in $(seq 60); do C=$(slice_json | jq -r --arg ip "$P1IP" '.items[].endpoints[] | select(.addresses[0]==$ip) | .conditions | "ready=\(.ready),serving=\(.serving),terminating=\(.terminating)"'); [ "${C%%,*}" = ready=false ] && break; sleep 1; done
rec unready_pod_condition "$C"
rec unready_pod_still_listed "$(slice_json | jq --arg ip "$P1IP" '[.items[].endpoints[] | select(.addresses[0]==$ip)] | length')"
rec unready_pod_running "$(k get pod "$P1" -o jsonpath='{.status.phase}')"
H=$(hits 150); rec hits_on_unready_pod "$(echo "$H" | awk -v p="$P1" '$2==p {print $1}' | grep . || echo 0)"
k exec "$P1" -- sh -c 'echo ok > /usr/share/nginx/html/healthz'
for _ in $(seq 60); do [ "$(slice_json | jq -r --arg ip "$P1IP" '.items[].endpoints[] | select(.addresses[0]==$ip) | .conditions.ready')" = true ] && break; sleep 1; done
rec restored_pod_ready "$(slice_json | jq -r --arg ip "$P1IP" '.items[].endpoints[] | select(.addresses[0]==$ip) | .conditions.ready')"
k scale deploy/web --replicas=5 >/dev/null; k rollout status deploy/web --timeout=180s >/dev/null
for _ in $(seq 30); do [ "$(slice_n)" = 5 ] && break; sleep 1; done
rec endpoints_at_5_replicas "$(slice_n)"
k scale deploy/web --replicas=0 >/dev/null
for _ in $(seq 60); do [ "$(slice_n)" = 0 ] && [ -z "$(k get pods -l app=web -o name)" ] && break; sleep 1; done
rec endpoints_at_0_replicas "$(slice_n)"
rec request_with_no_endpoints "$(k exec client -- wget -q -T 3 -O- http://web/ 2>&1 | grep -o -i 'connection refused\|timed out\|download timed out' | head -1 | tr 'A-Z' 'a-z')"
k scale deploy/web --replicas=3 >/dev/null; k rollout status deploy/web --timeout=180s >/dev/null
for _ in $(seq 30); do [ "$(slice_n)" = 3 ] && break; sleep 1; done

step "4. Finding a Service: environment variables and DNS"
rec early_pod_has_web_vars "$(k exec early -- env | grep -c '^WEB_SERVICE' || true)"
rec client_WEB_SERVICE_HOST "$( [ "$(k exec client -- printenv WEB_SERVICE_HOST)" = "$CIP" ] && echo cluster-ip || echo other)"
rec client_WEB_SERVICE_PORT "$(k exec client -- printenv WEB_SERVICE_PORT)"
rec client_WEB_PORT "$(k exec client -- printenv WEB_PORT | sed "s/$CIP/<cluster-ip>/")"
for name in web web.default web.default.svc.cluster.local; do
  rec "dns_${name//./_}" "$( [ "$(k exec client -- getent hosts $name | awk '{print $1}')" = "$CIP" ] && echo cluster-ip || echo fail)"; done
k create namespace other >/dev/null
k -n other run probe --image=alpine:latest --restart=Never --command -- sleep 3600 >/dev/null
k -n other wait --for=condition=Ready pod/probe --timeout=120s >/dev/null
rec other_ns_short_name "$(k -n other exec probe -- getent hosts web >/dev/null 2>&1 && echo resolves || echo fails)"
rec other_ns_qualified_name "$( [ "$(k -n other exec probe -- getent hosts web.default | awk '{print $1}')" = "$CIP" ] && echo cluster-ip || echo fail)"

step "5. A Service without a selector"
dk run -d --name svc-outside --network kind --label course.lab=svc nginx:alpine >/dev/null
for _ in $(seq 20); do OIP=$(dk inspect svc-outside -f '{{.NetworkSettings.Networks.kind.IPAddress}}'); [ -n "$OIP" ] && break; sleep 0.5; done
sed "s/OUTSIDE_IP/$OIP/" "$K8S/external.yaml" | k apply -f - >/dev/null
rec ext_has_selector "$(k get svc ext -o jsonpath='{.spec.selector}' | grep -q . && echo yes || echo no)"
rec ext_controller_slices "$(k get endpointslices -l kubernetes.io/service-name=ext,endpointslice.kubernetes.io/managed-by=endpointslice-controller.k8s.io -o name | wc -l)"
rec ext_our_slice_managed_by "$(k get endpointslice ext-1 -o jsonpath='{.metadata.labels.endpointslice\.kubernetes\.io/managed-by}')"
OK=no; for _ in $(seq 15); do k exec client -- wget -q -T 2 -O- http://ext/ 2>/dev/null | grep -q 'Welcome to nginx' && { OK=yes; break; }; sleep 1; done
rec ext_reaches_outside_container "$OK"
rec ext_cluster_ip_is_virtual "$(k get svc ext -o jsonpath='{.spec.clusterIP}' | grep -q '^10\.96\.' && echo yes || echo no)"

step "6. NodePort"
k apply -f "$K8S/nodeport.yaml" >/dev/null
rec np_node_port "$(k get svc web-np -o jsonpath='{.spec.ports[0].nodePort}')"
rec np_also_has_cluster_ip "$(in_cidr "$(k get svc web-np -o jsonpath='{.spec.clusterIP}')" "$SVC_CIDR")"
AUTO=$(k get svc web-np-auto -o jsonpath='{.spec.ports[0].nodePort}')
rec np_auto_port_in_dynamic_band "$( [ "$AUTO" -ge 30086 ] && [ "$AUTO" -le 32767 ] && echo yes || echo "no ($AUTO)")"
OKH=no; for _ in $(seq 20); do curl -s -m 2 http://127.0.0.1:8192/ | grep -q '^web-' && { OKH=yes; break; }; sleep 1; done
rec host_127_0_0_1_8192 "$OKH"
N=0; for n in svc-control-plane svc-worker svc-worker2; do dk exec svc-outside wget -q -T 3 -O- "http://$(node_ip $n):30080/" 2>/dev/null | grep -q '^web-' && N=$((N+1)); done
rec nodes_answering_30080 "$N/3"
TAG="probe-$RANDOM$RANDOM"
dk exec svc-outside wget -q -T 3 -O /dev/null "http://$(node_ip svc-worker):30080/$TAG" 2>/dev/null || true
sleep 1; SRC=$(k logs -l app=web --tail=50 2>/dev/null | grep "\"GET /$TAG " | awk '$1 ~ /^[0-9.]+$/ {print $1}' | head -1)
# node-owned: a node's InternalIP, or the .1 address kindnet gives each node inside its podCIDR
NODE_ADDRS=" $(for n in svc-control-plane svc-worker svc-worker2; do echo -n "$(node_ip $n) $(k get node $n -o jsonpath='{.spec.podCIDR}' | sed 's#0/24#1#') "; done)"
rec nodeport_src_seen_by_pod "$( [ "$SRC" = "$OIP" ] && echo client-ip || { echo "$NODE_ADDRS" | grep -q " $SRC " && echo node-address || echo "other ($SRC)"; })"
rec nodeport_duplicate "$(k create service nodeport dup --tcp=80:8080 --node-port=30080 2>&1 | grep -o 'provided port is already allocated' | head -1)"
rec nodeport_out_of_range "$(k create service nodeport dup2 --tcp=80:8080 --node-port=8080 2>&1 | grep -o 'provided port is not in the valid range. The range of valid ports is 30000-32767' | head -1)"
rec cluster_ip_from_outside "$(dk exec svc-outside wget -q -T 3 -O /dev/null "http://$CIP/" >/dev/null 2>&1 && echo reachable || echo unreachable)"

echo; echo "results in $OUT"
