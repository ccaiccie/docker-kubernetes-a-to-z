#!/usr/bin/env bash
# Lesson 10.03 lab: how kube-proxy implements Services. Builds the kind cluster "kp" twice, once with
# kube-proxy in iptables mode and once in nftables mode, and reads the rules each one programs:
# the path from cluster IP to a pod, random selection, rules per endpoint, the reject rule for a
# Service with no endpoints, session affinity, and localhost NodePorts. No ports published.
# Needs: docker, kind, kubectl, jq, python3 on PATH.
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
pod_eps() { k get pods -l app=web -o jsonpath='{range .items[*]}{.status.podIP}:8080{"\n"}{end}' | sort | paste -sd,; }
slice_n() { k get endpointslices -l kubernetes.io/service-name=web -o json | jq '[.items[].endpoints[]? | select(.conditions.ready)] | length'; }
wait_eps() { for _ in $(seq 90); do [ "$(slice_n)" = "$1" ] && break; sleep 1; done; sleep 3; }  # +3 s: kube-proxy's sync
distinct() { k exec client -- sh -c "for i in \$(seq $1); do wget -q -T 2 -O- http://web/; done" | sort -u | wc -l; }
src_seen() {  # which address the pods logged for a tagged request from the client pod
  local tag="t$RANDOM$RANDOM"; k exec client -- wget -q -T 2 -O /dev/null "http://web/$tag" 2>/dev/null || true; sleep 1
  k logs -l app=web --tail=40 | grep "\"GET /$tag " | awk '$1 ~ /^[0-9.]+$/ {print $1}' | head -1; }

new_cluster() {
  kd delete cluster --name kp >/dev/null 2>&1 || true
  for try in 1 2 3; do  # a busy machine can make kubeadm time out
    kd create cluster --name kp --image "$NODE_IMAGE" --config "$1" --wait 180s >"$W/kind-create.log" 2>&1 && break
    [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
    kd delete cluster --name kp >/dev/null 2>&1; sleep 5
  done
  k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
  for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name kp >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
  k apply -f "$K8S/web.yaml" >/dev/null
  k rollout status deploy/web --timeout=180s >/dev/null; k wait --for=condition=Ready pod/client --timeout=120s >/dev/null
  wait_eps 3
}

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"

step "1. iptables mode: from cluster IP to pod"
new_cluster "$K8S/kind-iptables.yaml"
CIP=$(k get svc web -o jsonpath='{.spec.clusterIP}')
rec ipt_kube_proxy_pods "$(k -n kube-system get ds kube-proxy -o jsonpath='{.status.numberReady}')"
rec ipt_proxier_log "$(k -n kube-system logs ds/kube-proxy 2>/dev/null | grep -o 'Using iptables Proxier' | head -1)"
NAT=$(node kp-worker iptables-save -t nat); echo "$NAT" > "$W/ipt-nat-3.txt"
SVC_CHAIN=$(echo "$NAT" | grep -- "-A KUBE-SERVICES -d $CIP/32 -p tcp" | grep -o 'KUBE-SVC-[A-Z0-9]*' | head -1)
rec ipt_services_rule_for_cluster_ip "$( [ -n "$SVC_CHAIN" ] && echo "jump to KUBE-SVC-…" || echo none)"
rec ipt_svc_chain_endpoint_jumps "$(echo "$NAT" | grep -c -- "-A $SVC_CHAIN .*-j KUBE-SEP-")"
rec ipt_probabilities "$(echo "$NAT" | grep -- "-A $SVC_CHAIN .*-j KUBE-SEP-" | grep -o 'probability [0-9.]*' | awk '{print $2}' | paste -sd,)"
SEPS=$(echo "$NAT" | grep -- "-A $SVC_CHAIN .*-j KUBE-SEP-" | grep -o 'KUBE-SEP-[A-Z0-9]*')
DNATS=$(for s in $SEPS; do echo "$NAT" | grep -- "-A $s " | grep -o -- '--to-destination [0-9.:]*' | awk '{print $2}'; done | sort | paste -sd,)
rec ipt_dnat_targets_are_pod_ips_8080 "$( [ "$DNATS" = "$(pod_eps)" ] && echo yes || echo "no ($DNATS)")"
rec ipt_same_rules_on_every_node "$(for n in kp-control-plane kp-worker kp-worker2; do node $n iptables-save -t nat | grep -c 'default/web:http'; done | sort -u | wc -l | sed 's/^1$/yes/')"
rec ipt_client_ip_preserved "$( [ "$(src_seen)" = "$(k get pod client -o jsonpath='{.status.podIP}')" ] && echo yes || echo no)"
rec ipt_spread_60_requests_distinct_pods "$(distinct 60)"

step "2. iptables mode: rules grow with endpoints"
R3=$(node kp-worker iptables-save -t nat | grep -c 'default/web:http')
k scale deploy/web --replicas=20 >/dev/null; k rollout status deploy/web --timeout=240s >/dev/null; wait_eps 20
R20=$(node kp-worker iptables-save -t nat | grep -c 'default/web:http')
rec ipt_web_nat_rules_3_endpoints "$R3"
rec ipt_web_nat_rules_20_endpoints "$R20"
rec ipt_rules_per_extra_endpoint "$(python3 -c "print(round(($R20-$R3)/17,2))")"
rec ipt_first_probability_20 "$(node kp-worker iptables-save -t nat | grep -- "-A $SVC_CHAIN .*-j KUBE-SEP-" | grep -o 'probability [0-9.]*' | head -1 | awk '{print $2}')"
k scale deploy/web --replicas=0 >/dev/null; wait_eps 0
for _ in $(seq 20); do [ -z "$(k get pods -l app=web -o name)" ] && break; sleep 1; done; sleep 2
rec ipt_no_endpoints_reject_rule "$(node kp-worker iptables-save -t filter | grep 'default/web:http has no endpoints' | grep -c -- '-j REJECT')"
rec ipt_no_endpoints_svc_chain "$(node kp-worker iptables-save -t nat | grep -c -- "-A $SVC_CHAIN .*-j KUBE-SEP-" || true)"
rec ipt_no_endpoints_request "$(k exec client -- wget -q -T 3 -O- http://web/ 2>&1 | grep -o -i 'connection refused' | head -1 | tr 'A-Z' 'a-z')"
k scale deploy/web --replicas=3 >/dev/null; k rollout status deploy/web --timeout=180s >/dev/null; wait_eps 3

step "3. iptables mode: session affinity and localhost NodePorts"
k patch svc web -p '{"spec":{"sessionAffinity":"ClientIP"}}' >/dev/null; sleep 4
rec ipt_affinity_60_requests_distinct_pods "$(distinct 60)"
rec ipt_affinity_timeout_rule "$(node kp-worker iptables-save -t nat | grep -- "-A $SVC_CHAIN " | grep -o -- '--rcheck --seconds [0-9]*' | head -1 | awk '{print $3}')"
rec ipt_affinity_default_timeout "$(k get svc web -o jsonpath='{.spec.sessionAffinityConfig.clientIP.timeoutSeconds}')"
rec ipt_nodeport_on_node_ip "$(node kp-worker curl -s -m 3 "http://$(k get node kp-worker -o jsonpath='{.status.addresses[0].address}'):30081/" | grep -c '^web-')"
rec ipt_nodeport_on_localhost "$(node kp-worker curl -s -m 3 http://127.0.0.1:30081/ | grep -c '^web-' || true)"

step "4. nftables mode: the same Service, different rules"
new_cluster "$K8S/kind-nftables.yaml"
CIP=$(k get svc web -o jsonpath='{.spec.clusterIP}')
rec nft_proxier_log "$(k -n kube-system logs ds/kube-proxy 2>/dev/null | grep -o 'Using nftables Proxier' | head -1)"
NFT=$(node kp-worker nft list table ip kube-proxy); echo "$NFT" > "$W/nft-table-3.txt"
rec nft_table_ip_kube_proxy "$( [ -n "$NFT" ] && echo present || echo missing)"
rec nft_iptables_svc_chains "$(node kp-worker iptables-save -t nat | grep -c '^:KUBE-SVC-' || true)"
rec nft_service_ips_map_has_cluster_ip "$(echo "$NFT" | awk '/map service-ips/,/}/' | grep -c "$CIP . tcp . 80")"
SVCCH=$(echo "$NFT" | grep -o 'chain service-[A-Z0-9]*-default/web/tcp/http' | head -1 | awk '{print $2}')
rec nft_service_chain "$( [ -n "$SVCCH" ] && echo "service-…-default/web/tcp/http" || echo none)"
SVCLINE=$(echo "$NFT" | awk -v c="chain $SVCCH {" 'index($0,c) {f=1; next} f && /^[[:space:]]*}[[:space:]]*$/ {exit} f {print}')
echo "$SVCLINE" > "$W/nft-service-chain-3.txt"
rec nft_service_chain_rules_3_endpoints "$(echo "$SVCLINE" | grep -c .)"
rec nft_random_selection "$(echo "$SVCLINE" | grep -o 'numgen random mod [0-9]*' | head -1)"
DN=$(echo "$SVCLINE" | grep -o '[0-9.]* \. 8080' | awk '{print $1":8080"}' | sort | paste -sd,)
rec nft_dnat_map_is_pod_ips_8080 "$( [ "$DN" = "$(pod_eps)" ] && echo yes || echo "no ($DN)")"
rec nft_endpoint_chains "$(echo "$NFT" | grep -c 'chain endpoint-.*default/web/tcp/http' || true)"
rec nft_client_ip_preserved "$( [ "$(src_seen)" = "$(k get pod client -o jsonpath='{.status.podIP}')" ] && echo yes || echo no)"
rec nft_spread_60_requests_distinct_pods "$(distinct 60)"
k patch svc web -p '{"spec":{"sessionAffinity":"ClientIP"}}' >/dev/null; sleep 4
rec nft_affinity_60_requests_distinct_pods "$(distinct 60)"
rec nft_affinity_sets "$(node kp-worker nft list table ip kube-proxy | grep -c 'set affinity-' || true)"
rec nft_nodeport_on_node_ip "$(node kp-worker curl -s -m 3 "http://$(k get node kp-worker -o jsonpath='{.status.addresses[0].address}'):30081/" | grep -c '^web-')"
rec nft_nodeport_on_localhost "$(node kp-worker curl -s -m 3 http://127.0.0.1:30081/ | grep -c '^web-' || true)"
echo "$(node kp-worker nft list table ip kube-proxy)" > "$W/nft-table-affinity.txt"
k patch svc web -p '{"spec":{"sessionAffinity":"None"}}' >/dev/null
k scale deploy/web --replicas=20 >/dev/null; k rollout status deploy/web --timeout=240s >/dev/null; wait_eps 20
NFT20=$(node kp-worker nft list table ip kube-proxy)
rec nft_service_chain_rules_20_endpoints "$(echo "$NFT20" | awk -v c="chain $SVCCH {" 'index($0,c) {f=1; next} f && /^[[:space:]]*}[[:space:]]*$/ {exit} f {print}' | grep -c .)"
rec nft_random_selection_20 "$(echo "$NFT20" | awk -v c="chain $SVCCH {" 'index($0,c) {f=1; next} f && /^[[:space:]]*}[[:space:]]*$/ {exit} f {print}' | grep -o 'numgen random mod [0-9]*' | head -1)"
k scale deploy/web --replicas=0 >/dev/null; wait_eps 0
for _ in $(seq 20); do [ -z "$(k get pods -l app=web -o name)" ] && break; sleep 1; done; sleep 2
rec nft_no_endpoints_map_entry "$(node kp-worker nft list map ip kube-proxy no-endpoint-services | grep "$CIP . tcp . 80" | grep -o 'goto reject-chain' | head -1)"
rec nft_no_endpoints_request "$(k exec client -- wget -q -T 3 -O- http://web/ 2>&1 | grep -o -i 'connection refused' | head -1 | tr 'A-Z' 'a-z')"

echo; echo "results in $OUT"
