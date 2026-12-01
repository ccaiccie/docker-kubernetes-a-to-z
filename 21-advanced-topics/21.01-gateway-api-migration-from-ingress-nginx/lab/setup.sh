#!/usr/bin/env bash
# Builds the lab: kind cluster -> Envoy Gateway v1.10.0 -> TLS cert -> manifests.
set -euo pipefail
cd "$(dirname "$0")"
CLUSTER=gwlab
EG_VERSION=v1.10.0

for bin in docker kind kubectl helm openssl; do
  command -v "$bin" >/dev/null || { echo "missing: $bin"; exit 1; }
done

echo "==> 1. kind cluster"
kind get clusters | grep -qx "$CLUSTER" || kind create cluster --name "$CLUSTER" --config kind-config.yaml
kubectl config use-context "kind-$CLUSTER"

echo "==> 2. Envoy Gateway $EG_VERSION (also installs its bundled Gateway API CRDs)"
helm upgrade --install eg oci://docker.io/envoyproxy/gateway-helm --version "$EG_VERSION" \
  -n envoy-gateway-system --create-namespace
kubectl wait --timeout=5m -n envoy-gateway-system deployment/envoy-gateway --for=condition=Available

echo "==> 3. namespaces, GatewayClass, apps"
kubectl apply -f manifests/00-namespaces.yaml
kubectl apply -f manifests/10-gatewayclass.yaml
kubectl apply -f manifests/30-apps.yaml

echo "==> 4. self-signed CA + app.example.com cert in namespace certs (TESTING ONLY)"
mkdir -p certs
if [ ! -f certs/app.example.com.crt ]; then
  openssl req -x509 -sha256 -nodes -days 365 -newkey rsa:2048 \
    -subj '/O=gwlab Inc./CN=gwlab-ca' -keyout certs/ca.key -out certs/ca.crt
  openssl req -out certs/app.example.com.csr -newkey rsa:2048 -nodes \
    -keyout certs/app.example.com.key -subj "/CN=app.example.com/O=gwlab" \
    -addext "subjectAltName=DNS:app.example.com"
  printf "subjectAltName=DNS:app.example.com\n" > certs/san.ext
  openssl x509 -req -days 365 -CA certs/ca.crt -CAkey certs/ca.key -set_serial 0 \
    -in certs/app.example.com.csr -out certs/app.example.com.crt -extfile certs/san.ext
fi
kubectl -n certs create secret tls app-tls \
  --key=certs/app.example.com.key --cert=certs/app.example.com.crt \
  --dry-run=client -o yaml | kubectl apply -f -

echo "==> 5. Gateway, routes, ReferenceGrant"
kubectl apply -f manifests/20-gateway.yaml
kubectl apply -f manifests/50-referencegrant.yaml
kubectl apply -f manifests/40-httproutes.yaml
kubectl -n app rollout status deploy/app-v1 --timeout=3m
kubectl -n app rollout status deploy/app-v2 --timeout=3m
kubectl -n infra wait gateway/eg --for=condition=Programmed --timeout=3m

echo "Done. Next: ./verify.sh"
