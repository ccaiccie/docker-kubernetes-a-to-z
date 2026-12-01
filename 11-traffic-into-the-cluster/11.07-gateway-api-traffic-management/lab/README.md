# Lab 11.07: Gateway API Traffic Management

HTTPRoute traffic features on a two-node kind cluster, with Traefik 3.8 and Gateway API v1.7.0 (standard) behind MetalLB. The lab covers:
- a 90/10 weighted canary
- header matching
- redirect and rewrite
- request and response header modifiers
- request mirroring
- a request timeout against a slow backend
- retries against a backend that alternates 503 and 200

## What it needs

- Linux with Docker, plus `jq` and `curl`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/). I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `alpine:latest`, `traefik:v3` (3.8.0), MetalLB v0.16.2 and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- The two test servers are small busybox `nc` scripts (`k8s/apps.yaml`, ConfigMap `test-servers`).
- No host ports are published. Host names under example.test are only sent as HTTP `Host` headers.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 23 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## What I measured (3 runs, 23/23 each)

| Step | Result |
|---|---|
| 1. weights 90/10 | 200 requests: web-a 180, web-b 20 (every run) |
| 2. headers | no header → web-a; `X-Canary: true` → web-b; `X-Canary: false` → web-a |
| 3. filters | `/old/page` → 301 `Location: http://filters.example.test/new`; `/api/users/7` → web-a sees `/users/7`; `X-Lab: added-by-gateway` on the request, `X-Served-By: gateway-api` on the response; `/mirror` ×5 → clients got web-a, web-b logged 5 copies |
| 4. timeouts | 3 s backend: 200 in ~3 s without a timeout; `timeouts.request: 1s` → 504 in ~1 s |
| 5. retries | no retry: 5 of 10 were 503; `retry: {attempts: 2, codes: [503]}`: 10 of 10 were 200 |
