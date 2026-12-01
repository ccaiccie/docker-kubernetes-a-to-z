#!/usr/bin/env bash
# Lesson 11.05 lab: TLS on Ingress with cert-manager v1.21.3 and Traefik Proxy v3.8 behind MetalLB.
# A self-signed root and a lab CA as cert-manager issuers, an Ingress whose certificate cert-manager
# creates from its tls section, verified HTTPS with curl, the controller's default certificate for
# unknown hosts, a Traefik-specific annotation (HTTPS-only), an annotation for another controller
# (ignored), and re-issuing a certificate.
# Creates the kind cluster "tls1" (1 control plane + 1 worker). No host ports are published: the
# LoadBalancer IP lives on the local kind Docker network. Every key and certificate is created in the
# cluster for example.test names and deleted with it.
# Needs: docker, kind, kubectl, jq, curl, openssl on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
MLB_CONTROLLER=quay.io/metallb/controller:v0.16.2
MLB_SPEAKER=quay.io/metallb/speaker:v0.16.2
TRAEFIK=traefik:v3
CM_IMAGES="quay.io/jetstack/cert-manager-controller:v1.21.3 quay.io/jetstack/cert-manager-cainjector:v1.21.3 quay.io/jetstack/cert-manager-webhook:v1.21.3"
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq curl openssl; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
get() { curl -s -m 3 "$1" 2>/dev/null | grep -q 'Welcome to nginx' && echo ok || echo failed; }
ip_of() { k get svc "$1" -o jsonpath='{.status.loadBalancer.ingress[0].ip}'; }
waitip() { for _ in $(seq 40); do [ -n "$(ip_of "$1")" ] && break; sleep 1; done; }

for img in nginx:alpine "$NODE_IMAGE" "$MLB_CONTROLLER" "$MLB_SPEAKER" "$TRAEFIK" $CM_IMAGES; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name tls1 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name tls1 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine "$MLB_CONTROLLER" "$MLB_SPEAKER" "$TRAEFIK" $CM_IMAGES --name tls1 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done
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
metadata: {name: tls1-pool, namespace: metallb-system}
spec:
  addresses: [$P2.255.160-$P2.255.165]
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata: {name: tls1-l2, namespace: metallb-system}
EOF2
  sleep 2; done
# hit HOST PATH -> the app name that answered, or the HTTP status code if no app did
hit() { local out code; out=$(curl -s -m 3 -w '\n%{http_code}' -H "Host: $1" "http://$LB$2" 2>/dev/null || true); code=$(echo "$out" | tail -1)
  if echo "$out" | grep -q '^app='; then echo "$out" | head -1 | sed 's/^app=\([^ ]*\).*/\1/'; else echo "$code"; fi; }
k apply -f "$K8S/traefik.yaml" >/dev/null
k apply -f "$K8S/apps.yaml" >/dev/null
k apply -f "$K8S/cert-manager-v1.21.3.yaml" >/dev/null
k -n traefik rollout status deploy/traefik --timeout=180s >/dev/null
for d in cert-manager cert-manager-cainjector cert-manager-webhook; do k -n cert-manager rollout status deploy/$d --timeout=180s >/dev/null; done
for d in web-a web-b fallback; do k rollout status deploy/$d --timeout=120s >/dev/null; done
for _ in $(seq 60); do LB=$(k -n traefik get svc traefik -o jsonpath='{.status.loadBalancer.ingress[0].ip}'); [ -n "$LB" ] && break; sleep 1; done
for _ in $(seq 60); do [ "$(curl -s -m 2 -o /dev/null -w '%{http_code}' "http://$LB/")" != 000 ] && break; sleep 1; done  # stale ARP entries from earlier runs can take a while

hs() { curl -s -m 5 --resolve "$1:443:$LB" --cacert "$W/ca.crt" "https://$1${2:-/}" 2>/dev/null | head -1 | sed -n 's/^app=\([^ ]*\).*/\1/p'; }
code_https() { curl -s -m 5 -o /dev/null -w '%{http_code}' --resolve "$1:443:$LB" --cacert "$W/ca.crt" "https://$1/" 2>/dev/null; echo " exit=$?"; }
servedcert() { echo | openssl s_client -connect "$LB:443" -servername "$1" 2>/dev/null | openssl x509 -noout "$2" 2>/dev/null; }

step "1. Issuers"
for _ in $(seq 60); do k apply -f "$K8S/issuers.yaml" >/dev/null 2>&1 && break; sleep 2; done  # the webhook takes a few seconds
k -n cert-manager wait --for=condition=Ready certificate/lab-ca --timeout=120s >/dev/null
for _ in $(seq 30); do [ "$(k get clusterissuer lab-ca -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')" = True ] && break; sleep 1; done
rec ca_ready "$(k -n cert-manager get certificate lab-ca -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')"
rec issuer_ready "$(k get clusterissuer lab-ca -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')"
k -n cert-manager get secret lab-ca -o jsonpath='{.data.ca\.crt}' | base64 -d > "$W/ca.crt"
rec ca_subject "$(openssl x509 -in "$W/ca.crt" -noout -subject | sed 's/^subject= *//')"

step "2. A certificate from an Ingress"
T0=$(date +%s); k apply -f "$K8S/ingress-secure.yaml" >/dev/null
for _ in $(seq 90); do [ "$(k get certificate secure-tls -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null)" = True ] && break; sleep 1; done
rec cert_ready_seconds "$(( $(date +%s) - T0 ))"
rec cert_created_by_shim "$(k get certificate secure-tls -o jsonpath='{.metadata.ownerReferences[0].kind}/{.metadata.ownerReferences[0].name}')"
rec secret_type "$(k get secret secure-tls -o jsonpath='{.type}')"
k get secret secure-tls -o jsonpath='{.data.tls\.crt}' | base64 -d > "$W/secure.crt"
rec cert_san "$(openssl x509 -in "$W/secure.crt" -noout -ext subjectAltName | tail -1 | tr -d ' ')"
rec cert_issuer "$(openssl x509 -in "$W/secure.crt" -noout -issuer | sed 's/^issuer= *//')"
NB=$(date -d "$(openssl x509 -in "$W/secure.crt" -noout -startdate | cut -d= -f2)" +%s); NA=$(date -d "$(openssl x509 -in "$W/secure.crt" -noout -enddate | cut -d= -f2)" +%s)
rec cert_days "$(( (NA - NB) / 86400 ))"
rec cert_renewal_due_days "$(( ( $(date -d "$(k get certificate secure-tls -o jsonpath='{.status.renewalTime}')" +%s) - NB ) / 86400 ))"
sleep 5
rec tls_section_only_https "$(curl -s -m 5 -o /dev/null -w '%{http_code}' --resolve secure.example.test:443:$LB --cacert "$W/ca.crt" https://secure.example.test/ 2>/dev/null)"
rec tls_section_only_http "$(curl -s -m 3 -H 'Host: secure.example.test' http://$LB/ | sed -n 's/^app=\([^ ]*\).*/\1/p')"
k annotate ingress secure traefik.ingress.kubernetes.io/router.tls=true --overwrite >/dev/null
for _ in $(seq 30); do [ "$(hs secure.example.test)" = web-a ] && break; sleep 1; done
rec https_verified "$(hs secure.example.test)"
rec https_verified_diag "$(curl -sS -m 5 -o /dev/null --resolve secure.example.test:443:$LB --cacert "$W/ca.crt" https://secure.example.test/ 2>&1 | head -1; echo " exit=$?")"
rec https_without_ca "$(curl -s -m 5 -o /dev/null --resolve secure.example.test:443:$LB https://secure.example.test/ 2>/dev/null; echo exit=$?)"
rec served_cert_secure "$(echo | openssl s_client -connect "$LB:443" -servername secure.example.test 2>/dev/null | openssl x509 -noout -ext subjectAltName 2>/dev/null | tail -1 | tr -d ' ')"
rec served_cert_unknown_host "$(servedcert nobody.example.test -subject | sed 's/^subject= *//')"
rec http_after_router_tls "$(curl -s -m 3 -o /dev/null -w '%{http_code}' -H 'Host: secure.example.test' http://$LB/)"

step "3. A Traefik annotation: HTTPS only"
k apply -f "$K8S/ingress-https-only.yaml" >/dev/null
for _ in $(seq 90); do [ "$(hs only.example.test)" = web-b ] && break; sleep 1; done
rec https_only_https "$(hs only.example.test)"
rec https_only_http "$(curl -s -m 3 -o /dev/null -w '%{http_code}' -H 'Host: only.example.test' http://$LB/)"

step "4. An annotation for a different controller"
k apply -f "$K8S/ingress-foreign-annotation.yaml" >/dev/null
for _ in $(seq 30); do curl -s -m 3 -H 'Host: rewrite.example.test' http://$LB/app/x | grep -q '^app=' && break; sleep 1; done
rec foreign_uri_seen "$(curl -s -m 3 -H 'Host: rewrite.example.test' http://$LB/app/x | sed -n 's/.*uri=\([^ ]*\).*/\1/p')"

step "5. Re-issuing"
S1=$(openssl x509 -in "$W/secure.crt" -noout -serial)
k delete secret secure-tls >/dev/null
for _ in $(seq 60); do k get secret secure-tls >/dev/null 2>&1 && break; sleep 1; done
for _ in $(seq 60); do [ "$(k get certificate secure-tls -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}')" = True ] && break; sleep 1; done
S2=$(k get secret secure-tls -o jsonpath='{.data.tls\.crt}' | base64 -d | openssl x509 -noout -serial)
rec reissued_new_serial "$( [ -n "$S2" ] && [ "$S1" != "$S2" ] && echo yes || echo no)"
for _ in $(seq 30); do [ "$(servedcert secure.example.test -serial)" = "$S2" ] && break; sleep 1; done
rec traefik_serves_new_cert "$( [ "$(servedcert secure.example.test -serial)" = "$S2" ] && echo yes || echo no)"
rec https_after_reissue "$(hs secure.example.test)"

echo; echo "results in $OUT"
