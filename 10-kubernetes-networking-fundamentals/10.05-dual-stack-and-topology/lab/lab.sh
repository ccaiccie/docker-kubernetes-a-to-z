#!/usr/bin/env bash
# Lesson 10.05 lab: dual-stack and topology. A dual-stack kind cluster "ds" whose two workers are
# labelled zone-a and zone-b: IPv4 and IPv6 for nodes, pods and Services, ipFamilyPolicy and
# ipFamilies, per-family EndpointSlices, IPv6 traffic and AAAA records, internalTrafficPolicy:
# Local, and trafficDistribution (PreferSameZone, PreferSameNode). No ports published.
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
fam() { python3 -c 'import ipaddress,sys; print(",".join("IPv%d" % ipaddress.ip_address(a).version for a in sys.argv[1:]))' "$@"; }
svcf() { k get svc "$1" -o jsonpath="{$2}"; }
# n requests from a client pod to a URL; prints the distinct pods that answered
who() { k exec "$1" -- sh -c "for i in \$(seq $3); do wget -q -T 2 -O- '$2'; done" 2>/dev/null | sort -u; }
zone_of_pod() { k get node "$(k get pod "$1" -o jsonpath='{.spec.nodeName}')" -o jsonpath='{.metadata.labels.topology\.kubernetes\.io/zone}{"\n"}'; }
zones_of() { for p in $1; do zone_of_pod "$p"; done | sort -u | paste -sd,; }
slices_ready() { k get endpointslices -l kubernetes.io/service-name="$1" -o json | jq '[.items[].endpoints[]? | select(.conditions.ready)] | length'; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name ds --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name ds >/dev/null 2>&1; sleep 5
done
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 3 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 3 ] || { echo "only $(k get nodes --no-headers | wc -l) of 3 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name ds >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
k apply -f "$K8S/apps.yaml" >/dev/null
k rollout status deploy/web --timeout=180s >/dev/null; k rollout status deploy/solo --timeout=180s >/dev/null
k wait --for=condition=Ready pod/client-a pod/client-b --timeout=120s >/dev/null

step "1. Two address families everywhere"
rec node_zones "$(k get nodes -o json | jq -r '[.items[] | "\(.metadata.name)=\(.metadata.labels["topology.kubernetes.io/zone"] // "none")"] | join(",")')"
rec node_internal_ip_families "$(fam $(k get node ds-worker -o jsonpath='{.status.addresses[?(@.type=="InternalIP")].address}'))"
rec node_podcidrs_families "$(fam $(k get node ds-worker -o jsonpath='{.spec.podCIDRs[*]}' | sed 's#/[0-9]*##g'))"
rec node_podcidr_v6_prefix "$(k get node ds-worker -o jsonpath='{.spec.podCIDRs[1]}' | grep -o '/[0-9]*$')"
rec service_cidrs "$(dk exec ds-control-plane sh -c 'grep -o -- "--service-cluster-ip-range=[^ ]*" /etc/kubernetes/manifests/kube-apiserver.yaml' | cut -d= -f2)"
rec cluster_cidrs "$(dk exec ds-control-plane sh -c 'grep -o -- "--cluster-cidr=[^ ]*" /etc/kubernetes/manifests/kube-controller-manager.yaml' | cut -d= -f2)"
P=$(k get pods -l app=web -o jsonpath='{.items[0].metadata.name}')
rec pod_ips_families "$(fam $(k get pod "$P" -o jsonpath='{.status.podIPs[*].ip}'))"
rec pod_ip_field_family "$(fam "$(k get pod "$P" -o jsonpath='{.status.podIP}')")"
rec pod_eth0_has_global_v6 "$(k exec client-a -- ip -6 -o addr show dev eth0 scope global | grep -c inet6)"

step "2. Services: ipFamilyPolicy and ipFamilies"
k apply -f "$K8S/families.yaml" >/dev/null
for s in web-default web-dual web-dual-v6first web-v6only; do
  rec "${s//-/_}" "policy=$(svcf $s .spec.ipFamilyPolicy) families=$(svcf $s '.spec.ipFamilies[*]' | tr ' ' ',') clusterIPs=$(fam $(svcf $s '.spec.clusterIPs[*]')) clusterIP=$(fam $(svcf $s .spec.clusterIP))"
done
rec change_primary_family "$(k patch svc web-dual -p '{"spec":{"ipFamilies":["IPv6","IPv4"]}}' 2>&1 | grep -o 'is invalid\|expected an IPv6 value as indicated by `ipFamilies\[0\]`' | paste -sd' ' -)"
rec drop_secondary_family "$(k patch svc web-dual -p '{"spec":{"ipFamilyPolicy":"SingleStack","ipFamilies":["IPv4"]}}' >/dev/null 2>&1 && echo "allowed: clusterIPs=$(fam $(svcf web-dual '.spec.clusterIPs[*]'))" || echo rejected)"
k patch svc web-dual -p '{"spec":{"ipFamilyPolicy":"PreferDualStack","ipFamilies":["IPv4","IPv6"]}}' >/dev/null
for _ in $(seq 30); do [ "$(k get endpointslices -l kubernetes.io/service-name=web-dual -o name | wc -l)" = 2 ] && break; sleep 1; done
rec web_dual_slices "$(k get endpointslices -l kubernetes.io/service-name=web-dual -o jsonpath='{.items[*].addressType}' | tr ' ' '\n' | sort | paste -sd,)"
sleep 3
rec web_dual_rules_v4_v6 "$(dk exec ds-worker iptables-save -t nat | grep -c 'default/web-dual:http') $(dk exec ds-worker ip6tables-save -t nat | grep -c 'default/web-dual:http')"
rec web_dual_v6_dnat_targets_are_v6 "$(dk exec ds-worker ip6tables-save -t nat | grep 'default/web-dual:http' | grep -o 'to-destination \[[0-9a-f:]*\]:80' | grep -c . )"
rec web_default_slices "$(k get endpointslices -l kubernetes.io/service-name=web-default -o jsonpath='{.items[*].addressType}' | tr ' ' '\n' | sort | paste -sd,)"

step "3. IPv6 traffic and AAAA records"
sleep 3
V4=$(svcf web-dual '.spec.clusterIPs[0]'); V6=$(svcf web-dual '.spec.clusterIPs[1]')
rec http_v4_cluster_ip "$(who client-a "http://$V4/" 1 | grep -c '^web-')"
rec http_v6_cluster_ip "$(who client-a "http://[$V6]/" 1 | grep -c '^web-')"
P6=$(k get pod "$P" -o jsonpath='{.status.podIPs[1].ip}')
rec http_v6_pod_direct "$(who client-b "http://[$P6]/" 1 | grep -c '^web-')"
C6=$(k get pod client-b -o jsonpath='{.status.podIPs[1].ip}'); k exec client-b -- wget -q -T 2 -O /dev/null "http://[$P6]/v6probe" 2>/dev/null || true
SEEN=no; for _ in $(seq 10); do [ "$(k logs "$P" --tail=50 | grep '"GET /v6probe ' | awk '$1 ~ /:/ {print $1}' | tail -1)" = "$C6" ] && { SEEN=yes; break; }; sleep 1; done
rec v6_server_sees_client_v6 "$SEEN"
SRC6=$(k logs "$P" --tail=50 | grep '"GET /v6probe ' | awk '$1 ~ /:/ {print $1}' | tail -1)
NODES6=" $(k get nodes -o jsonpath='{range .items[*]}{.status.addresses[?(@.type=="InternalIP")].address} {end}') "
echo "debug: server=$(k get pod $P -o jsonpath='{.spec.nodeName}') client-b=$(k get pod client-b -o jsonpath='{.spec.nodeName}') src=$SRC6 client=$C6" >> "$W/v6debug.txt"
rec v6_seen_source_kind "$( [ "$SRC6" = "$C6" ] && echo client || { echo "$NODES6" | grep -q " $SRC6 " && echo node || echo "other"; })"
aaaa() { k exec client-a -- nslookup -type=AAAA "$1.default.svc.cluster.local" 2>/dev/null | awk '/^Name:/ {n=1; next} n && /^Address/ {print $2}' | paste -sd,; }
a4() { k exec client-a -- nslookup -type=A "$1.default.svc.cluster.local" 2>/dev/null | awk '/^Name:/ {n=1; next} n && /^Address/ {print $2}' | paste -sd,; }
rec dns_web_dual "A=$(fam $(a4 web-dual) 2>/dev/null) AAAA=$(fam $(aaaa web-dual) 2>/dev/null)"
rec dns_web_default "A=$(fam $(a4 web-default) 2>/dev/null) AAAA=$(X=$(aaaa web-default); [ -n "$X" ] && fam $X || echo none)"
rec dns_web_v6only "A=$(X=$(a4 web-v6only); [ -n "$X" ] && fam $X || echo none) AAAA=$(fam $(aaaa web-v6only) 2>/dev/null)"
rec dns_dual_aaaa_is_v6_cluster_ip "$( [ "$(aaaa web-dual)" = "$V6" ] && echo yes || echo no)"

step "4. internalTrafficPolicy: Local"
k apply -f "$K8S/locality.yaml" >/dev/null; sleep 4
SOLO=$(k get pods -l app=solo -o jsonpath='{.items[0].metadata.name}')
rec solo_zone "$(zone_of_pod "$SOLO")"
rec solo_local_from_same_node "$(who client-a http://solo-local/ 5 | grep -c '^solo-')"
rec solo_local_from_other_node "$(k exec client-b -- wget -q -T 3 -O- http://solo-local/ 2>&1 | grep -o -i 'connection refused\|timed out' | head -1 | tr 'A-Z' 'a-z' | sed 's/^$/answered/')"
rec solo_local_rule_on_other_node "$(dk exec ds-worker2 iptables-save | grep 'default/solo-local:http has no local endpoints' | grep -o -- '-j [A-Z]*' | head -1)"
rec solo_cluster_from_other_node "$(who client-b http://solo-cluster/ 5 | grep -c '^solo-')"

step "5. trafficDistribution"
for _ in $(seq 30); do [ "$(k get endpointslices -l kubernetes.io/service-name=web-zone -o json | jq '[.items[].endpoints[]? | select(.hints.forZones)] | length')" = 4 ] && break; sleep 1; done
rec web_zone_hints "$(k get endpointslices -l kubernetes.io/service-name=web-zone -o json | jq -r '[.items[] | select(.addressType=="IPv4") | .endpoints[] | "\(.zone)->\(.hints.forZones[0].name)"] | sort | join(",")')"
rec web_node_hints_for_nodes "$(k get endpointslices -l kubernetes.io/service-name=web-node -o json | jq '[.items[] | select(.addressType=="IPv4") | .endpoints[] | select(.hints.forNodes and .hints.forNodes[0].name == .nodeName)] | length')"
rec web_zone_pods_per_zone "$(for z in zone-a zone-b; do echo -n "$z=$(k get pods -l app=web -o json | jq --arg z $z -r '[.items[].spec.nodeName] | .[]' | while read n; do k get node $n -o jsonpath='{.metadata.labels.topology\.kubernetes\.io/zone}{"\n"}'; done | grep -cx $z) "; done | sed 's/ $//')"
sleep 3
A_DEF=$(who client-a http://web-default/ 80); A_ZONE=$(who client-a http://web-zone/ 80); B_ZONE=$(who client-b http://web-zone/ 80); A_NODE=$(who client-a http://web-node/ 80)
rec default_from_a_pods "$(echo "$A_DEF" | grep -c '^web-')"
rec default_from_a_zones "$(zones_of "$A_DEF")"
rec zone_from_a_pods "$(echo "$A_ZONE" | grep -c '^web-')"
rec zone_from_a_zones "$(zones_of "$A_ZONE")"
rec zone_from_b_zones "$(zones_of "$B_ZONE")"
rec node_from_a_zones "$(zones_of "$A_NODE")"
rec solo_zone_hint "$(k get endpointslices -l kubernetes.io/service-name=solo-zone -o json | jq -r '[.items[] | select(.addressType=="IPv4") | .endpoints[].hints.forZones[0].name] | join(",")')"
rec solo_zone_from_b "$(who client-b http://solo-zone/ 5 | grep -c '^solo-')"

echo; echo "results in $OUT"
