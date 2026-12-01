#!/usr/bin/env bash
# Lesson 12.07 lab: what a service mesh does, by hand. A lab CA issues short-lived certificates;
# sidecar proxies (native sidecars) do mutual TLS between frontend and backend while the apps speak
# plain HTTP to localhost; the backend's sidecar authorizes callers by certificate identity. Then an
# intruder tries without a certificate, with plain HTTP, straight to the app port, with a wrong
# identity from the same CA, and with the right name from a different CA.
# Creates the kind cluster "mesh1" (1 control plane + 1 worker). No ports published. Every key is
# created in work/ and deleted by cleanup.
# Needs: docker, kind, kubectl, jq, openssl on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq openssl; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
x() { k -n shop exec "$1" -c "$2" -- sh -c "$3" 2>/dev/null || true; }
mkcert() { # name CN extra-ext-line signer-prefix
  openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -subj "/CN=$2" -keyout "$W/$1.key" -out "$W/$1.csr" >/dev/null 2>&1
  printf '%s\n' "$3" > "$W/$1.ext"
  openssl x509 -req -in "$W/$1.csr" -CA "$W/$4.crt" -CAkey "$W/$4.key" -CAcreateserial -days 1 -extfile "$W/$1.ext" -out "$W/$1.crt" >/dev/null 2>&1; }
mkca() { openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 1 -subj "/CN=$2" \
  -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" -keyout "$W/$1.key" -out "$W/$1.crt" >/dev/null 2>&1; }

for img in nginx:alpine "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name mesh1 --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name mesh1 >/dev/null 2>&1; sleep 5
done
for _ in $(seq 60); do [ "$(k get nodes --no-headers | wc -l)" = 2 ] && break; sleep 2; done
[ "$(k get nodes --no-headers | wc -l)" = 2 ] || { echo "only $(k get nodes --no-headers | wc -l) of 2 nodes joined: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
for _ in 1 2 3; do kd load docker-image nginx:alpine --name mesh1 >>"$W/kind-load.log" 2>&1 && break; sleep 2; done

step "0. Certificates from a lab CA"
mkca ca "lab mesh CA"
mkcert backend backend "subjectAltName=DNS:backend.shop.svc.cluster.local
extendedKeyUsage=serverAuth" ca
mkcert frontend frontend "subjectAltName=URI:spiffe://cluster.local/ns/shop/sa/frontend
extendedKeyUsage=clientAuth" ca
mkcert impostor impostor "extendedKeyUsage=clientAuth" ca
mkca rogue-ca "rogue CA"
mkcert rogue frontend "subjectAltName=URI:spiffe://cluster.local/ns/shop/sa/frontend
extendedKeyUsage=clientAuth" rogue-ca
rec frontend_identity "$(openssl x509 -in "$W/frontend.crt" -noout -ext subjectAltName | tail -1 | tr -d ' ')"
NB=$(date -d "$(openssl x509 -in "$W/frontend.crt" -noout -startdate | cut -d= -f2)" +%s); NA=$(date -d "$(openssl x509 -in "$W/frontend.crt" -noout -enddate | cut -d= -f2)" +%s)
rec cert_lifetime_hours "$(( (NA - NB) / 3600 ))"
k create ns shop >/dev/null; for _ in $(seq 30); do k -n shop get sa default >/dev/null 2>&1 && break; sleep 1; done
k -n shop create secret generic backend-certs --from-file=tls.crt="$W/backend.crt" --from-file=tls.key="$W/backend.key" --from-file=ca.crt="$W/ca.crt" >/dev/null
k -n shop create secret generic frontend-certs --from-file=tls.crt="$W/frontend.crt" --from-file=tls.key="$W/frontend.key" --from-file=ca.crt="$W/ca.crt" >/dev/null
k -n shop create secret generic intruder-certs --from-file=impostor.crt="$W/impostor.crt" --from-file=impostor.key="$W/impostor.key" \
  --from-file=rogue.crt="$W/rogue.crt" --from-file=rogue.key="$W/rogue.key" --from-file=ca.crt="$W/ca.crt" >/dev/null
k apply -f "$K8S/app.yaml" >/dev/null
k -n shop wait --for=condition=Ready pod/backend pod/frontend pod/intruder --timeout=180s >/dev/null

step "1. Native sidecars"
rec backend_sidecar_kind "$(k -n shop get pod backend -o jsonpath='{.spec.initContainers[0].name} restartPolicy={.spec.initContainers[0].restartPolicy}')"
rec backend_sidecar_running "$(k -n shop get pod backend -o jsonpath='{.status.initContainerStatuses[0].started} {.status.initContainerStatuses[0].ready}')"
rec backend_app_listens "$(x backend app 'netstat -ltn 2>/dev/null | grep -c 127.0.0.1:8080')"

step "2. The app speaks plain HTTP; the sidecars do mutual TLS"
URL=https://backend.shop.svc.cluster.local:8443/
for _ in $(seq 30); do x frontend app 'wget -q -O- http://127.0.0.1:9000/' | grep -q '^app=backend' && break; sleep 1; done
rec frontend_via_sidecar "$(x frontend app 'wget -q -O- http://127.0.0.1:9000/' | head -1)"
rec tls_version "$(x intruder c "curl -sv --cacert /certs/ca.crt --cert /certs/impostor.crt --key /certs/impostor.key -o /dev/null $URL 2>&1 | sed -n 's/.*SSL connection using \([^ ]*\).*/\1/p' | head -1")"

step "3. The intruder"
code() { x intruder c "curl -s -o /dev/null -w '%{http_code}' --max-time 5 $1; echo ' exit='\$?" ; }
rec no_cert "$(code "--cacert /certs/ca.crt $URL")"
rec no_cert_message "$(x intruder c "curl -s --max-time 5 --cacert /certs/ca.crt $URL" | grep -o 'No required SSL certificate was sent' | head -1)"
rec plain_http "$(code "http://backend.shop.svc.cluster.local:8443/")"
BIP=$(k -n shop get pod backend -o jsonpath='{.status.podIP}')
rec app_port_direct "$(code "http://$BIP:8080/")"
rec impostor "$(code "--cacert /certs/ca.crt --cert /certs/impostor.crt --key /certs/impostor.key $URL")"
rec impostor_message "$(x intruder c "curl -s --max-time 5 --cacert /certs/ca.crt --cert /certs/impostor.crt --key /certs/impostor.key $URL" | head -1)"
rec rogue_ca "$(code "--cacert /certs/ca.crt --cert /certs/rogue.crt --key /certs/rogue.key $URL")"

echo; echo "results in $OUT"
