#!/usr/bin/env bash
# Five checks: status, reachability, 90/10 split + canary, redirect + TLS, ReferenceGrant break/fix.
set -euo pipefail
cd "$(dirname "$0")"
HOST=app.example.com

echo "== Check 1: status"
kubectl -n infra get gateway eg
kubectl -n app get httproute app-route -o jsonpath='{range .status.parents[*].conditions[*]}{.type}={.status} ({.reason}){"\n"}{end}'
echo "-- rogue route in unlabeled namespace 'other' (expect NOT Accepted):"
kubectl -n other get httproute rogue -o jsonpath='{range .status.parents[*].conditions[*]}{.type}={.status} ({.reason}){"\n"}{end}' || true

echo "== Check 2: port-forward the Envoy service (official quickstart label selector)"
ENVOY_SVC=$(kubectl get svc -n envoy-gateway-system \
  --selector=gateway.envoyproxy.io/owning-gateway-namespace=infra,gateway.envoyproxy.io/owning-gateway-name=eg \
  -o jsonpath='{.items[0].metadata.name}')
kubectl -n envoy-gateway-system port-forward "service/$ENVOY_SVC" 8080:80 8443:443 >/dev/null 2>&1 &
PF=$!; trap 'kill $PF 2>/dev/null || true' EXIT; sleep 3
CURL=(curl -s --resolve "$HOST:8443:127.0.0.1" --cacert certs/ca.crt)
"${CURL[@]}" -i "https://$HOST:8443/" | grep -iE "^HTTP|x-served-by|^v[12]"

echo "== Check 3: 100 requests (expect ~90 v1 / ~10 v2), then canary header (expect all v2)"
for i in $(seq 100); do "${CURL[@]}" "https://$HOST:8443/"; done | sort | uniq -c
for i in $(seq 10); do "${CURL[@]}" -H "env: canary" "https://$HOST:8443/"; done | sort | uniq -c

echo "== Check 4: HTTP -> HTTPS redirect (expect 301) and TLS handshake"
curl -sI -H "Host: $HOST" http://127.0.0.1:8080/ | grep -iE "^HTTP|^location"
"${CURL[@]}" -o /dev/null -w "TLS ok, HTTP %{http_code}, verify=%{ssl_verify_result}\n" "https://$HOST:8443/old-api/users"

echo "== Check 5: delete the ReferenceGrant -> https listener ResolvedRefs=False (RefNotPermitted)"
kubectl delete -f manifests/50-referencegrant.yaml
sleep 5
kubectl -n infra get gateway eg -o jsonpath='{range .status.listeners[?(@.name=="https")].conditions[*]}{.type}={.status} ({.reason}){"\n"}{end}'
kubectl apply -f manifests/50-referencegrant.yaml
sleep 5
echo "-- after re-applying the grant:"
kubectl -n infra get gateway eg -o jsonpath='{range .status.listeners[?(@.name=="https")].conditions[*]}{.type}={.status} ({.reason}){"\n"}{end}'

echo "== Bonus: translate the legacy Ingress (needs ingress2gateway installed)"
if command -v ingress2gateway >/dev/null; then
  ingress2gateway print --providers=ingress-nginx --input-file ingress-sample.yaml
else
  echo "skip: go install github.com/kubernetes-sigs/ingress2gateway@v1.2.0"
fi
