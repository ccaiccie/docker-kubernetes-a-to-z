#!/usr/bin/env bash
# Lesson 11.04 lab: Ingress explained, with Traefik Proxy v3.8 as the Ingress controller behind a
# MetalLB LoadBalancer IP. Host rules, path rules (Prefix vs Exact), a defaultBackend, IngressClass
# (a class nobody serves, the default class), the status address, a missing backend and no endpoints.
# Creates the kind cluster "ing1" (1 control plane + 1 worker) and installs MetalLB v0.16.2 and
# Traefik from k8s/. No host ports are published: the LoadBalancer IP lives on the local kind Docker
# network, reachable only from this machine. Host names under example.test are sent as Host headers.
# Needs: docker, kind, kubectl, jq, curl on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
MLB_CONTROLLER=quay.io/metallb/controller:v0.16.2
MLB_SPEAKER=quay.io/metallb/speaker:v0.16.2
TRAEFIK=traefik:v3
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq curl; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
get() { curl -s -m 3 "$1" 2>/dev/null | grep -q 'Welcome to nginx' && echo ok || echo failed; }
ip_of() { k get svc "$1" -o jsonpath='{.status.loadBalancer.ingress[0].ip}'; }
waitip() { for _ in $(seq 40); do [ -n "$(ip_of "$1")" ] && break; sleep 1; done; }

for img in nginx:alpine "$NODE_IMAGE" "$MLB_CONTROLLER" "$MLB_SPEAKER" "$TRAEFIK"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name ing1 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name ing1 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine "$MLB_CONTROLLER" "$MLB_SPEAKER" "$TRAEFIK" --name ing1 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
for _ in $(seq 30); do k get sa default >/dev/null 2>&1 && break; sleep 1; done
SUBNET=$(dk network inspect kind -f '{{range .IPAM.Config}}{{.Subnet}} {{end}}' | tr ' ' '\n' | grep -v : | head -1)
GW=$(dk network inspect kind -f '{{range .IPAM.Config}}{{.Gateway}} {{end}}' | tr ' ' '\n' | grep -v : | grep . | head -1)
P2=$(echo "$SUBNET" | cut -d. -f1-2)
k apply -f "$K8S/metallb-native-v0.16.2.yaml" >/dev/null
k -n metallb-system rollout status deploy/controller --timeout=180s >/dev/null
k -n metallb-system rollout status ds/speaker --timeout=180s >/dev/null
for _ in $(seq 60); do  # the validating webhook needs a few seconds before it accepts pools
  cat <<EOF2 | k apply -f - >/dev/null 2>&1 && break
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata: {name: ing1-pool, namespace: metallb-system}
spec:
  addresses: [$P2.255.150-$P2.255.155]
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata: {name: ing1-l2, namespace: metallb-system}
EOF2
  sleep 2; done
# hit HOST PATH -> the app name that answered, or the HTTP status code if no app did
hit() { local out code; out=$(curl -s -m 3 -w '\n%{http_code}' -H "Host: $1" "http://$LB$2" 2>/dev/null || true); code=$(echo "$out" | tail -1)
  if echo "$out" | grep -q '^app='; then echo "$out" | head -1 | sed 's/^app=\([^ ]*\).*/\1/'; else echo "$code"; fi; }
k apply -f "$K8S/traefik.yaml" >/dev/null
k apply -f "$K8S/apps.yaml" >/dev/null
k -n traefik rollout status deploy/traefik --timeout=180s >/dev/null
for d in web-a web-b fallback; do k rollout status deploy/$d --timeout=120s >/dev/null; done
for _ in $(seq 60); do LB=$(k -n traefik get svc traefik -o jsonpath='{.status.loadBalancer.ingress[0].ip}'); [ -n "$LB" ] && break; sleep 1; done
for _ in $(seq 60); do [ "$(curl -s -m 2 -o /dev/null -w '%{http_code}' "http://$LB/")" != 000 ] && break; sleep 1; done  # stale ARP entries from earlier runs can take a while

step "0. The controller"
rec traefik_version "$(k -n traefik exec deploy/traefik -- traefik version 2>/dev/null | awk '/^Version/{print $2}')"
rec traefik_lb_ip "$( [ -n "$LB" ] && echo assigned || echo pending)"
rec ingressclass_controller "$(k get ingressclass traefik -o jsonpath='{.spec.controller}')"
rec no_ingress_yet "$(hit a.example.test /)"
rec published_host_ports_0000 "$(dk ps --filter name=ing1- --format '{{.Ports}}' | grep -c '0\.0\.0\.0' || true)"

step "1. Host rules"
k apply -f "$K8S/ingress-hosts.yaml" >/dev/null
for _ in $(seq 30); do [ "$(hit a.example.test /)" = web-a ] && break; sleep 1; done
rec host_a "$(hit a.example.test /)"
rec host_b "$(hit b.example.test /anything)"
rec host_unknown "$(hit nobody.example.test /)"
for _ in $(seq 30); do ST=$(k get ingress by-host -o jsonpath='{.status.loadBalancer.ingress[0].ip}'); [ -n "$ST" ] && break; sleep 1; done
rec status_is_controller_ip "$( [ "$ST" = "$LB" ] && echo yes || echo "no: $ST")"

step "2. Path rules"
k apply -f "$K8S/ingress-paths.yaml" >/dev/null
for _ in $(seq 30); do [ "$(hit paths.example.test /a)" = web-a ] && break; sleep 1; done
rec path_a "$(hit paths.example.test /a)"
rec path_a_slash "$(hit paths.example.test /a/)"
rec path_a_sub "$(hit paths.example.test /a/x/y)"
rec path_ab "$(hit paths.example.test /ab)"
rec path_b "$(hit paths.example.test /b)"
rec path_exact "$(hit paths.example.test /exact)"
rec path_exact_sub "$(hit paths.example.test /exact/x)"
rec path_exact_slash "$(hit paths.example.test /exact/)"
rec path_root "$(hit paths.example.test /)"
# Traefik's providers.kubernetesingress.strictprefixmatching (default false) switches to element-wise matching.
k -n traefik patch deploy traefik --type=json -p '[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--providers.kubernetesingress.strictprefixmatching=true"}]' >/dev/null
k -n traefik rollout status deploy/traefik --timeout=180s >/dev/null
for _ in $(seq 45); do [ "$(hit paths.example.test /a)" = web-a ] && break; sleep 1; done
rec strict_path_ab "$(hit paths.example.test /ab)"
rec strict_path_a_sub "$(hit paths.example.test /a/x/y)"

step "3. A defaultBackend"
k apply -f "$K8S/ingress-default.yaml" >/dev/null
for _ in $(seq 30); do [ "$(hit nobody.example.test /)" = fallback ] && break; sleep 1; done
rec default_unknown_host "$(hit nobody.example.test /)"
rec default_unmatched_path "$(hit paths.example.test /zzz)"
rec default_does_not_override "$(hit a.example.test /)"

step "4. IngressClass"
k apply -f "$K8S/ingress-other-class.yaml" >/dev/null; sleep 5
rec other_class_routed "$(hit other.example.test /)"
rec other_class_status "$(k get ingress other-class -o jsonpath='{.status.loadBalancer.ingress[0].ip}')"
k annotate ingressclass traefik ingressclass.kubernetes.io/is-default-class=true --overwrite >/dev/null
k apply -f "$K8S/ingress-no-class.yaml" >/dev/null
rec no_class_assigned "$(k get ingress no-class -o jsonpath='{.spec.ingressClassName}')"
for _ in $(seq 30); do [ "$(hit noclass.example.test /)" = web-b ] && break; sleep 1; done
rec no_class_routed "$(hit noclass.example.test /)"

step "5. When the backend isn't there"
k apply -f "$K8S/ingress-ghost.yaml" >/dev/null; sleep 5
rec missing_service "$(hit ghost.example.test /)"
k scale deploy/web-a --replicas=0 >/dev/null; k wait --for=delete pod -l app=web-a --timeout=60s >/dev/null 2>&1 || true; sleep 4
rec no_endpoints "$(hit a.example.test /)"
k delete ingress catch-all >/dev/null; sleep 5
rec missing_service_no_default "$(hit ghost.example.test /)"
rec no_endpoints_no_default "$(hit a.example.test /)"
rec other_class_no_default "$(hit other.example.test /)"
k scale deploy/web-a --replicas=1 >/dev/null; k rollout status deploy/web-a --timeout=120s >/dev/null
for _ in $(seq 30); do [ "$(hit a.example.test /)" = web-a ] && break; sleep 1; done
rec endpoints_back "$(hit a.example.test /)"

echo; echo "results in $OUT"
