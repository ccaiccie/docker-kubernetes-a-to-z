#!/usr/bin/env bash
# Lesson 10.01 lab: the Kubernetes network model and CNI. Pod CIDRs and pod IPs, pod-to-pod
# traffic without NAT (same node and across nodes), one network namespace per pod, hostNetwork,
# what kind's CNI plugin (kindnet) set up on a node, a CNI plugin run by hand, and SNAT when
# traffic leaves the cluster. Creates the kind cluster "net" (3 nodes) and one container
# "net-outside" on Docker's "kind" network. No ports published.
# Needs: docker, kind, kubectl, jq on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq python3; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
node() { local n=$1; shift; dk exec "$n" "$@"; }
ip_of() { k get pod "$1" -o jsonpath='{.status.podIP}'; }
node_ip() { k get node "$1" -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}'; }
in_cidr() { python3 -c 'import ipaddress,sys; print("yes" if ipaddress.ip_address(sys.argv[1]) in ipaddress.ip_network(sys.argv[2]) else "no")' "$1" "$2"; }
# the client address nginx logged for the most recent request (default log format starts with it)
last_src() { k logs server --tail=1 | awk '{print $1}'; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
# a busy machine can make kubeadm time out: try up to three times
for try in 1 2 3; do
  kd create cluster --name net --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name net >/dev/null 2>&1; sleep 5
done
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name net >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
k apply -f "$K8S/pods.yaml" >/dev/null
k wait --for=condition=Ready pod/server pod/client-same pod/client-other pod/duo pod/hostnet --timeout=120s >/dev/null

step "1. Address ranges: nodes, pods, Services"
CP=net-control-plane; W1=net-worker; W2=net-worker2
rec cni_pods "$(k -n kube-system get pods -o name | grep -c kindnet)"
rec cluster_pod_cidr "$(node $CP sh -c 'grep -o -- "--cluster-cidr=[^ ]*" /etc/kubernetes/manifests/kube-controller-manager.yaml' | cut -d= -f2)"
rec service_cidr "$(node $CP sh -c 'grep -o -- "--service-cluster-ip-range=[^ ]*" /etc/kubernetes/manifests/kube-apiserver.yaml' | cut -d= -f2)"
for n in $CP $W1 $W2; do rec "podcidr_$n" "$(k get node $n -o jsonpath='{.spec.podCIDR}')"; done
KNET=$(dk network inspect kind -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' | tr ' ' '\n' | grep -v : | head -1)
rec node_ips_in_docker_kind_network "$(for n in $CP $W1 $W2; do in_cidr "$(node_ip $n)" "$KNET"; done | sort -u | paste -sd,)"
ALLIN=yes; NPODS=0
while read -r name ip nd hostnet; do
  [ "$hostnet" = true ] && continue; NPODS=$((NPODS+1))
  [ "$(in_cidr "$ip" "$(k get node "$nd" -o jsonpath='{.spec.podCIDR}')")" = yes ] || ALLIN="no ($name)"
done < <(k get pods -A -o json | jq -r '.items[] | select(.status.podIP) | "\(.metadata.name) \(.status.podIP) \(.spec.nodeName) \(.spec.hostNetwork // false)"')
rec pod_network_pods "$NPODS"
rec every_pod_ip_in_its_node_podcidr "$ALLIN"
rec hostnet_pod_ip_is_node_ip "$( [ "$(ip_of hostnet)" = "$(node_ip $W1)" ] && echo yes || echo no)"
rec kube_proxy_uses_host_network "$(k -n kube-system get pods -l k8s-app=kube-proxy -o jsonpath='{.items[0].spec.hostNetwork}')"

step "2. Pod to pod: no NAT, same node and across nodes"
SIP=$(ip_of server)
k exec client-same -- wget -q -T 3 -O /dev/null "http://$SIP/"
rec same_node_src_seen "$( [ "$(last_src)" = "$(ip_of client-same)" ] && echo client-pod-ip || echo "other ($(last_src))")"
k exec client-other -- wget -q -T 3 -O /dev/null "http://$SIP/"
rec cross_node_src_seen "$( [ "$(last_src)" = "$(ip_of client-other)" ] && echo client-pod-ip || echo "other ($(last_src))")"
node $W2 sh -c "curl -s -m 3 -o /dev/null http://$SIP/"
rec node_agent_src_seen "$(L=$(last_src); [ "$L" = "$(node_ip $W2)" ] && echo node-ip || echo "other ($L)")"
rec ttl_same_node "$(k exec client-same -- ping -c1 -W2 "$SIP" | grep -o 'ttl=[0-9]*' | cut -d= -f2)"
rec ttl_cross_node "$(k exec client-other -- ping -c1 -W2 "$SIP" | grep -o 'ttl=[0-9]*' | cut -d= -f2)"

step "3. One network namespace per pod"
rec duo_same_ip_both_containers "$( [ "$(k exec duo -c web -- hostname -i)" = "$(k exec duo -c sidecar -- hostname -i)" ] && echo yes || echo no)"
rec duo_sidecar_reaches_web_on_localhost "$(k exec duo -c sidecar -- wget -q -T 3 -O- http://localhost/ | grep -q 'Welcome to nginx' && echo yes || echo no)"
for _ in $(seq 60); do R=$(k get pod clash -o jsonpath='{.status.containerStatuses[?(@.name=="second")].restartCount}'); [ "${R:-0}" -ge 1 ] && break; sleep 1; done
rec clash_first_ready "$(k get pod clash -o jsonpath='{.status.containerStatuses[?(@.name=="first")].ready}')"
rec clash_second_restarts_ge1 "$( [ "${R:-0}" -ge 1 ] && echo yes || echo no)"
rec clash_second_error "$({ k logs clash -c second 2>/dev/null; k logs clash -c second --previous 2>/dev/null; } | grep -o 'bind() to 0.0.0.0:80 failed (98: Address in use)' | head -1)"

step "4. What the CNI plugin set up on a node"
rec cni_conf_files "$(node $W1 ls /etc/cni/net.d | paste -sd,)"
rec cni_plugin_chain "$(node $W1 cat /etc/cni/net.d/10-kindnet.conflist | jq -r '[.plugins[].type] | join(",")')"
rec cni_ipam "$(node $W1 cat /etc/cni/net.d/10-kindnet.conflist | jq -r '.plugins[0].ipam.type')"
rec cni_bins_include "$(node $W1 ls /opt/cni/bin | grep -xE 'ptp|host-local|portmap|loopback|bridge' | paste -sd,)"
POD_IF=$(k exec client-same -- cat /sys/class/net/eth0/iflink)
rec pod_eth0_peer_on_node "$(node $W1 ip -o link | awk -F': ' -v i="$POD_IF" '$1==i {print $2}' | cut -d@ -f1 | sed 's/[0-9a-f]\{8\}$/<id>/')"
rec route_to_pod_on_node "$(node $W1 ip route get "$(ip_of client-same)" | grep -o 'dev [^ ]*' | sed 's/[0-9a-f]\{8\}$/<id>/')"
OTHER=$(node $W1 ip route | awk -v c="$(k get node $W2 -o jsonpath='{.spec.podCIDR}')" '$1==c {print $3}')
rec route_to_worker2_podcidr_via "$( [ "$OTHER" = "$(node_ip $W2)" ] && echo worker2-node-ip || echo "other ($OTHER)")"
LOCAL_PODS=$(k get pods -A -o json | jq --arg n $W1 '[.items[] | select(.spec.nodeName==$n and (.spec.hostNetwork|not) and .status.podIP)] | length')
IPAM_DIR=$(node $W1 cat /etc/cni/net.d/10-kindnet.conflist | jq -r '.plugins[0].ipam.dataDir // "/var/lib/cni/networks"')/kindnet
rec ipam_state_dir "$IPAM_DIR"
IPAM_FILES=$(node $W1 sh -c "ls $IPAM_DIR | grep -c '^[0-9]'")
rec ipam_files_match_pods_on_worker1 "$( [ "$IPAM_FILES" = "$LOCAL_PODS" ] && echo "yes ($IPAM_FILES)" || echo "no ($IPAM_FILES vs $LOCAL_PODS)")"

step "5. Run a CNI plugin by hand"
rec cni_version_cmd "$(node $W1 sh -c 'echo "{\"cniVersion\":\"1.0.0\"}" | CNI_COMMAND=VERSION /opt/cni/bin/ptp' | jq -r '.supportedVersions | index("1.0.0") | if . then "lists 1.0.0" else "no" end')"
node $W1 ip netns add cni-demo
# exactly what a container runtime does: parameters in environment variables, the config on stdin
cni() { dk exec -i -e CNI_COMMAND=$1 -e CNI_CONTAINERID=demo1 -e CNI_NETNS=/var/run/netns/cni-demo -e CNI_IFNAME=eth0 -e CNI_PATH=/opt/cni/bin $W1 /opt/cni/bin/ptp < "$K8S/cni-demo.json"; }
ADD=$(cni ADD)
echo "$ADD" > "$W/cni-add-result.json"
DEMO_IP=$(echo "$ADD" | jq -r '.ips[0].address')
rec cni_add_ip "$DEMO_IP"
rec cni_add_gateway "$(echo "$ADD" | jq -r '.ips[0].gateway')"
rec netns_eth0_has_ip "$(node $W1 ip -n cni-demo -o -4 addr show eth0 | grep -c "${DEMO_IP%/*}")"
rec ipam_file_for_demo "$(node $W1 sh -c "tr -d \"\\r\" < /var/lib/cni/networks/demo-net/${DEMO_IP%/*} | head -1")"
rec node_route_to_demo "$(node $W1 ip route get "${DEMO_IP%/*}" | grep -c 'dev veth')"
cni DEL
rec after_del_netns_eth0 "$(node $W1 ip -n cni-demo -o link | grep -c eth0 || true)"
rec after_del_ipam_file "$(node $W1 sh -c "[ -e /var/lib/cni/networks/demo-net/${DEMO_IP%/*} ] && echo present || echo gone")"
node $W1 ip netns del cni-demo; node $W1 rm -rf /var/lib/cni/networks/demo-net

step "6. Leaving the cluster: SNAT to the node's IP"
dk run -d --name net-outside --network kind --label course.lab=net nginx:alpine >/dev/null
for _ in $(seq 20); do OIP=$(dk inspect net-outside -f '{{.NetworkSettings.Networks.kind.IPAddress}}'); [ -n "$OIP" ] && break; sleep 0.5; done
k exec client-other -- sh -c "for i in 1 2 3 4 5 6 7 8 9 10; do wget -q -T 2 -O /dev/null http://$OIP/ && exit 0; sleep 1; done; exit 1"
SRC=$(dk logs net-outside 2>/dev/null | grep 'GET / ' | tail -1 | awk '{print $1}')
rec outside_sees_src "$( [ "$SRC" = "$(node_ip $W2)" ] && echo node-ip || { [ "$SRC" = "$(ip_of client-other)" ] && echo pod-ip || echo "other ($SRC)"; })"
rec outside_to_pod_ip "$(dk exec net-outside wget -q -T 3 -O /dev/null "http://$SIP/" >/dev/null 2>&1 && echo reachable || echo unreachable)"
rec masq_rule_present "$(node $W2 sh -c "{ iptables-save -t nat 2>/dev/null; nft list ruleset 2>/dev/null; } | grep -ci masquerade" | awk "{print (\$1>0)?\"yes\":\"no\"}")"

echo; echo "results in $OUT"
