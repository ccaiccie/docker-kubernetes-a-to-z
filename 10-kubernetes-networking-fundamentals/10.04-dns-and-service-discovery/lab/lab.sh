#!/usr/bin/env bash
# Lesson 10.04 lab: DNS and service discovery. CoreDNS and the kubelet's DNS settings, a pod's
# resolv.conf, every record type (Service A, SRV, headless, pod A, hostname/subdomain, PTR), how
# the search list and ndots multiply queries (read from CoreDNS's query log), DNS policies,
# headless Services and readiness, and what a CoreDNS outage breaks. Creates the kind cluster
# "dns" (3 nodes). No ports published. Test names live in a local zone (example.test) served by
# CoreDNS itself, so nothing is sent to your own DNS servers.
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
ipof() { k get pod "$@" -o jsonpath='{.status.podIP}'; }
pod_ips() { k get pods -l app=web -o jsonpath='{.items[*].status.podIP}' | tr ' ' '\n' | sort | paste -sd,; }
# answers from busybox nslookup in the client pod: "A" addresses or SRV "port target" lines
ns_a() { k exec client -- nslookup -type=A "$1" 2>/dev/null | awk '/^Name:/ {n=1; next} n && /^Address/ {print $2}' | sort | paste -sd,; }
ns_srv() { k exec client -- nslookup -type=SRV "$1" 2>/dev/null | grep -o 'port = [0-9]*\|service = [0-9 ]*[^ ]*' | paste -sd' ' ; }
corelogs() { for p in $(k -n kube-system get pods -l k8s-app=kube-dns -o name); do k -n kube-system logs "$p" 2>/dev/null; done; }
# queries CoreDNS logged for one lookup from pod $1 of name $2: "TYPE name" lines, in order seen
queries() {
  local ip; ip=$(ipof "$1"); corelogs | grep " $ip:" > "$W/q-before.txt" || true
  k exec "$1" -- getent hosts "$2" > "$W/q-answer.txt" 2>/dev/null || true; sleep 2
  corelogs | grep " $ip:" > "$W/q-after.txt" || true
  grep -vxFf "$W/q-before.txt" "$W/q-after.txt" | grep -o '"[A-Z]* IN [^ ]*' | sed 's/^"//; s/ IN / /' || true
}

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name dns --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name dns >/dev/null 2>&1; sleep 5
done
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name dns >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
k apply -f "$K8S/apps.yaml" >/dev/null
k rollout status deploy/web --timeout=180s >/dev/null
k wait --for=condition=Ready pod/client pod/db1 --timeout=120s >/dev/null; k -n team wait --for=condition=Ready pod/client --timeout=120s >/dev/null

step "1. CoreDNS and the kubelet"
DNSIP=$(k -n kube-system get svc kube-dns -o jsonpath='{.spec.clusterIP}')
rec dns_service_name "kube-dns"
rec dns_service_ip "$DNSIP"
rec coredns_replicas "$(k -n kube-system get deploy coredns -o jsonpath='{.status.readyReplicas}')"
rec kube_dns_endpoints "$(k -n kube-system get endpointslices -l kubernetes.io/service-name=kube-dns -o json | jq '[.items[].endpoints[] | select(.conditions.ready)] | length')"
rec kubelet_cluster_dns "$(dk exec dns-worker sh -c "grep -A1 '^clusterDNS:' /var/lib/kubelet/config.yaml | tail -1 | tr -d ' -'")"
rec kubelet_cluster_domain "$(dk exec dns-worker sh -c "grep '^clusterDomain:' /var/lib/kubelet/config.yaml | awk '{print \$2}'")"
CF=$(k -n kube-system get cm coredns -o jsonpath='{.data.Corefile}'); echo "$CF" > "$W/Corefile.orig"
rec corefile_plugins "$(echo "$CF" | awk '/^\.:53/ {f=1; next} f && /^}/ {exit} f' | awk 'NF && $1 !~ /^[{}]/ && $1 != "}" && prev_depth==0 {print $1} {if ($0 ~ /{/) prev_depth++; if ($0 ~ /}/) prev_depth--}' | paste -sd,)"
rec corefile_kubernetes_zones "$(echo "$CF" | grep -o 'kubernetes [^{]*' | sed 's/ *$//')"
rec corefile_forward "$(echo "$CF" | grep -o 'forward [^{]*' | sed 's/ *$//')"

step "2. A pod's resolv.conf"
RC=$(k exec client -- cat /etc/resolv.conf)
rec pod_nameserver "$(echo "$RC" | awk '/^nameserver/ {print $2}' | paste -sd,)"
rec pod_nameserver_is_kube_dns "$( [ "$(echo "$RC" | awk '/^nameserver/ {print $2}' | head -1)" = "$DNSIP" ] && echo yes || echo no)"
# only the cluster's own search domains are recorded; anything after them comes from the node
rec pod_search_cluster_part "$(echo "$RC" | awk '/^search/ {for (i=2;i<=NF;i++) print $i}' | grep 'cluster\.local$' | paste -sd' ')"
rec pod_search_extra_from_node "$(echo "$RC" | awk '/^search/ {for (i=2;i<=NF;i++) print $i}' | grep -vc 'cluster\.local$' || true)"
rec pod_options "$(echo "$RC" | awk '/^options/ {$1=""; print}' | sed 's/^ //')"
rec team_pod_first_search "$(k -n team exec client -- cat /etc/resolv.conf | awk '/^search/ {print $2}')"

step "3. Records"
CIP=$(k get svc web -o jsonpath='{.spec.clusterIP}')
rec a_service "$( [ "$(ns_a web.default.svc.cluster.local)" = "$CIP" ] && echo cluster-ip || echo "other ($(ns_a web.default.svc.cluster.local))")"
rec srv_service "$(k exec client -- nslookup -type=SRV _http._tcp.web.default.svc.cluster.local 2>/dev/null | awk '/service =/ {print "port " $(NF-1) " target " $NF}' | head -1)"
rec a_headless_count "$(ns_a web-h.default.svc.cluster.local | tr ',' '\n' | grep -c .)"
rec a_headless_are_pod_ips "$( [ "$(ns_a web-h.default.svc.cluster.local)" = "$(pod_ips)" ] && echo yes || echo no)"
rec srv_headless_answers "$(k exec client -- nslookup -type=SRV _http._tcp.web-h.default.svc.cluster.local 2>/dev/null | grep -c 'web-h.default.svc.cluster.local')"
P1=$(k get pods -l app=web -o jsonpath='{.items[0].metadata.name}'); P1IP=$(ipof "$P1"); DASH=${P1IP//./-}
rec a_pod_dashed "$( [ "$(ns_a "$DASH.default.pod.cluster.local")" = "$P1IP" ] && echo pod-ip || echo fail)"
rec a_pod_service_scoped "$( [ "$(ns_a "$DASH.web.default.svc.cluster.local")" = "$P1IP" ] && echo pod-ip || echo fail)"
rec db1_hostname "$(k exec db1 -- hostname)"
rec db1_fqdn "$(k exec db1 -- hostname -f)"
rec a_db1_fqdn "$( [ "$(ns_a db-1.grp.default.svc.cluster.local)" = "$(ipof db1)" ] && echo pod-ip || echo fail)"
rec ptr_cluster_ip "$(k exec client -- nslookup "$CIP" 2>/dev/null | grep -o 'name = [^ ]*' | awk '{print $3}' | head -1)"
rec team_short_name "$(k -n team exec client -- getent hosts web >/dev/null 2>&1 && echo resolves || echo fails)"
rec team_qualified "$( [ "$(k -n team exec client -- getent hosts web.default | awk '{print $1}')" = "$CIP" ] && echo cluster-ip || echo fail)"

step "4. Search list and ndots, counted in CoreDNS's query log"
# turn on the log plugin and serve a test zone locally (no forwarding upstream)
k -n kube-system get cm coredns -o json | python3 -c '
import json,sys
cm=json.load(sys.stdin); cf=cm["data"]["Corefile"]
cf=cf.replace(".:53 {\n", ".:53 {\n    log\n",1)
cf=cf.replace("    forward ", "    hosts {\n       10.123.0.42 db.example.test\n       fallthrough\n    }\n    forward ",1)
cm["data"]["Corefile"]=cf; print(json.dumps(cm))' | k replace -f - >/dev/null
k -n kube-system rollout restart deploy/coredns >/dev/null; k -n kube-system rollout status deploy/coredns --timeout=180s >/dev/null
sed "s/KUBE_DNS_IP/$DNSIP/" "$K8S/probes.yaml" | k apply -f - >/dev/null
k wait --for=condition=Ready pod/probe5 pod/probe1 --timeout=120s >/dev/null; sleep 3
k -n kube-system get cm coredns -o jsonpath='{.data.Corefile}' > "$W/Corefile.lab"
rec probe5_resolv "$(k exec probe5 -- cat /etc/resolv.conf | grep -v '^#' | grep -v '^nameserver' | paste -sd'|')"
for t in "probe5 web" "probe5 web.default" "probe5 db.example.test" "probe5 db.example.test." "probe1 db.example.test" "probe5 nothere.example.test"; do
  set -- $t; Q=$(queries "$1" "$2"); KEY=$(echo "${1}_${2}" | tr '.-' '__' | sed 's/_$/_dot/')
  echo "$Q" > "$W/queries-$KEY.txt"
  # names in search-list order (two CoreDNS replicas log independently, so log order isn't kept)
  rec "q_${KEY}_names" "$(for suf in .default.svc.cluster.local. .svc.cluster.local. .cluster.local. ''; do
      n="${2%.}.${suf#.}"; [ -z "$suf" ] && n="${2%.}."; echo "$Q" | awk '{print $2}' | grep -qx "$n" && { [ -z "$suf" ] && echo "(as typed)" || echo "+$suf"; }; done | paste -sd' ')"
  rec "q_${KEY}_distinct_lookups" "$(echo "$Q" | grep . | sort -u | wc -l)"
  rec "q_${KEY}_types" "$(echo "$Q" | awk 'NF {print $1}' | sort -u | paste -sd,)"
  A=$(awk '{print $1}' "$W/q-answer.txt" | head -1); rec "q_${KEY}_answer" "$( [ "$A" = "$CIP" ] && echo cluster-ip || echo "${A:-none}")"
done

step "5. DNS policies"
k apply -f "$K8S/policies.yaml" >/dev/null
k wait --for=condition=Ready pod/pol-default pod/pol-hostnet-clusterfirst pod/pol-hostnet-withhostnet --timeout=120s >/dev/null
for p in pol-default pol-hostnet-clusterfirst pol-hostnet-withhostnet; do
  NS1=$(k exec $p -- awk '/^nameserver/ {print $2; exit}' /etc/resolv.conf)
  rec "${p//-/_}_nameserver" "$( [ "$NS1" = "$DNSIP" ] && echo kube-dns || echo node-resolver)"
  # lookups are only tested through kube-dns: a node-resolver pod would send them to your own DNS servers
  [ "$NS1" = "$DNSIP" ] && rec "${p//-/_}_resolves_web_default" "$(k exec $p -- getent hosts web.default.svc.cluster.local >/dev/null 2>&1 && echo yes || echo no)"
done
rec default_policy_field "$(k get pod client -o jsonpath='{.spec.dnsPolicy}')"

step "6. Headless Services follow readiness"
k exec "$P1" -- rm /usr/share/nginx/html/healthz
for _ in $(seq 60); do [ "$(ns_a web-h.default.svc.cluster.local | tr ',' '\n' | grep -c .)" = 2 ] && break; sleep 1; done
rec headless_with_one_unready "$(ns_a web-h.default.svc.cluster.local | tr ',' '\n' | grep -c .)"
rec headless_unready_ip_listed "$(ns_a web-h.default.svc.cluster.local | tr ',' '\n' | grep -cx "$P1IP" || true)"
rec publish_not_ready_count "$(ns_a web-h-all.default.svc.cluster.local | tr ',' '\n' | grep -c .)"
rec normal_service_still_one_ip "$( [ "$(ns_a web.default.svc.cluster.local)" = "$CIP" ] && echo yes || echo no)"
k exec "$P1" -- sh -c 'echo ok > /usr/share/nginx/html/healthz'
for _ in $(seq 60); do [ "$(ns_a web-h.default.svc.cluster.local | tr ',' '\n' | grep -c .)" = 3 ] && break; sleep 1; done
rec headless_restored "$(ns_a web-h.default.svc.cluster.local | tr ',' '\n' | grep -c .)"

step "7. When CoreDNS is down"
k -n kube-system scale deploy/coredns --replicas=0 >/dev/null
for _ in $(seq 60); do [ -z "$(k -n kube-system get pods -l k8s-app=kube-dns -o name)" ] && break; sleep 1; done; sleep 3
T0=$(date +%s%N); OKN=$(k exec client -- getent hosts web >/dev/null 2>&1 && echo resolves || echo fails); T1=$(date +%s%N)
rec outage_lookup "$OKN"
rec outage_lookup_seconds "$(( (T1-T0)/1000000000 ))"
rec outage_cluster_ip_still_works "$(k exec client -- wget -q -T 3 -O- "http://$CIP/" 2>/dev/null | grep -c '^web-' || true)"
rec outage_by_name "$(k exec client -- wget -q -T 15 -O- http://web/ >/dev/null 2>&1 && echo works || echo fails)"
k -n kube-system scale deploy/coredns --replicas=2 >/dev/null; k -n kube-system rollout status deploy/coredns --timeout=180s >/dev/null; sleep 3
rec after_restore_lookup "$(k exec client -- getent hosts web >/dev/null 2>&1 && echo resolves || echo fails)"

echo; echo "results in $OUT"
