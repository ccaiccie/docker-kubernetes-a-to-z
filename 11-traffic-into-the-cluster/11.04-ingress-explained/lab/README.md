# Lab 11.04: Ingress Explained

Ingress on a two-node kind cluster, with Traefik Proxy 3.8 as the Ingress controller behind one MetalLB LoadBalancer IP. The lab covers:
- host rules
- path rules: Prefix vs Exact, and Traefik's `strictPrefixMatching`
- a defaultBackend
- IngressClass, including a class nobody serves and the default class
- the status address
- missing backends and Services with no ready pods

## What it needs

- Linux with Docker, plus `jq` and `curl`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/). I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `traefik:v3` (Traefik 3.8.0), `kindest/node:v1.37.0` and MetalLB v0.16.2. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- `k8s/traefik.yaml` installs Traefik from plain YAML (RBAC trimmed from Traefik's v3.8 reference). MetalLB's manifest is included unmodified.
- No host ports are published. Host names under example.test are only sent as HTTP `Host` headers.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 33 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## What I measured (3 runs, 33/33 each)

| Step | Result |
|---|---|
| 0. controller | Traefik 3.8.0; IngressClass `traefik` → `traefik.io/ingress-controller`; 404 before any Ingress |
| 1. hosts | a.example.test → web-a, b.example.test → web-b, unknown host → 404; Ingress status = Traefik's LB IP |
| 2. paths | Prefix `/a` matched `/a`, `/a/`, `/a/x/y` and also `/ab`; with `strictPrefixMatching=true`, `/ab` → 404. Exact `/exact` only; `/exact/x` and `/exact/` → 404 |
| 3. defaultBackend | unknown host and unmatched path → fallback; matching rules still win |
| 4. classes | class `other` ignored (no status); with `traefik` marked default, a classless Ingress got `ingressClassName: traefik` and was served |
| 5. backends | missing Service and zero ready pods → fallback while the catch-all existed, 404 after deleting it |
