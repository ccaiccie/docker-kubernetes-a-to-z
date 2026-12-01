# Lab: Kubernetes Gateway API on kind with Envoy Gateway v1.10

Companion lab for **Kubernetes Gateway API: Migrating Off Ingress NGINX** (2026-11-27).
Everything runs locally, so there is **no cloud cost**. Delete the cluster when you finish.

## Version pins (checked 2026-11-27)
| Component | Version | Source |
|---|---|---|
| kind | v0.33.0 (default node image: Kubernetes v1.37.0) | kind.sigs.k8s.io/docs/user/quick-start |
| Envoy Gateway | v1.10.0 (supports Kubernetes 1.34–1.37, bundles Gateway API v1.6.1) | gateway.envoyproxy.io/news/releases/matrix |
| ingress2gateway (optional) | v1.2.0 | github.com/kubernetes-sigs/ingress2gateway/releases |

Prerequisites: `docker`, `kind`, `kubectl`, `helm`, `openssl`, `curl`. About 4 GB free RAM.

Install kind (Linux amd64), from the official quick start:
```bash
[ $(uname -m) = x86_64 ] && curl -Lo ./kind https://kind.sigs.k8s.io/dl/v0.33.0/kind-linux-amd64
chmod +x ./kind && sudo mv ./kind /usr/local/bin/kind
```

## Run it
```bash
./setup.sh     # cluster, Envoy Gateway, cert, manifests
./verify.sh    # 5 checks + optional ingress2gateway translation
./cleanup.sh   # kind delete cluster --name gwlab
```

## What gets built
| Namespace | Objects | Why |
|---|---|---|
| (cluster) | GatewayClass `eg` → `gateway.envoyproxy.io/gatewayclass-controller` | Infrastructure provider layer |
| `infra` | Gateway `eg`: `http` :80 and `https` :443 (Terminate), allowedRoutes `from: Selector` on `shared-gateway-access: "true"` | Cluster operator layer |
| `certs` | Secret `app-tls` (self-signed, testing only) + ReferenceGrant from Gateways in `infra` | Cross-namespace certificate pattern |
| `app` (labeled) | echo `app-v1`/`app-v2`; HTTPRoute `http-to-https` (301) and `app-route` (canary header → v2, `/old-api` → `/api` rewrite, 90/10 split, `x-served-by` response header, timeouts) | Application developer layer |
| `other` (unlabeled) | HTTPRoute `rogue` | Proves the listener selector rejects it |

## Expected results
1. `kubectl -n infra get gateway eg` shows `PROGRAMMED True`; `app-route` parents show `Accepted=True`, `ResolvedRefs=True`. `rogue` is not accepted.
2. `curl` through the port-forward returns `v1` or `v2` plus `x-served-by: gateway-eg`.
3. 100 requests give roughly 90 `v1` / 10 `v2` (a proportional split, so it won't be exact). `env: canary` always gives `v2`.
4. `http://` gives `301` with `location: https://app.example.com/`. HTTPS verifies against `certs/ca.crt`.
5. Deleting the ReferenceGrant flips the https listener to `ResolvedRefs=False` (`RefNotPermitted`). Re-applying it recovers.

## Translate a legacy Ingress
```bash
go install github.com/kubernetes-sigs/ingress2gateway@v1.2.0
ingress2gateway print --providers=ingress-nginx --input-file ingress-sample.yaml
ingress2gateway print --providers=ingress-nginx --input-file ingress-sample.yaml --emitter envoy-gateway
```
Expect a `WARN` for `configuration-snippet`. It has no portable equivalent, so review every warning.

## Notes
- kind has no cloud load balancer, so tests use `kubectl port-forward` like the official Envoy Gateway quickstart. `cloud-provider-kind` is an alternative (its README calls it alpha).
- The self-signed CA is for testing only.
