# Lab 11.06: Gateway API for Beginners

Gateway API v1.7.0 (standard channel) on a two-node kind cluster, with Traefik 3.8 as the Gateway controller behind a MetalLB LoadBalancer IP. The lab covers:
- the GatewayClass and Gateway status
- a Gateway that accepts routes only from labelled namespaces
- HTTPRoutes owned by app namespaces, and their status
- a cross-namespace backend and ReferenceGrant
- path matching

## What it needs

- Linux with Docker, plus `jq` and `curl`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/). I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `traefik:v3` (3.8.0), MetalLB v0.16.2 and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- `k8s/gateway-api-v1.7.0-standard-install.yaml` is the unmodified release file. `k8s/traefik.yaml` installs Traefik with RBAC from its v3.8 reference.
- No host ports are published. Host names under example.test are only sent as HTTP `Host` headers.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 29 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## What I measured (3 runs, 29/29 each)

| Step | Result |
|---|---|
| 0. API | 10 CRDs, bundle v1.7.0, standard; GatewayClass `traefik` Accepted (Handled), cluster-scoped |
| 1. Gateway | `infra/shared`, HTTP listener on 8000, routes only from namespaces labelled `shared-gateway-access=true`: Accepted, Programmed, address = LB IP, 0 routes, 404 |
| 2. route-a | a.example.test → web-a; Accepted, ResolvedRefs; listener shows 1 attached route |
| 3. route-b | unlabelled namespace: 404, Accepted False NotAllowedByListeners; labelled: web-b, Accepted |
| 4. cross-namespace | /shared → shared/web-c: 500 and ResolvedRefs False RefNotPermitted; with a ReferenceGrant in `shared`: web-c |
| 5. paths | PathPrefix /a matched /a/x, not /ab; Exact /exact only; listener kinds HTTPRoute, GRPCRoute |
