# Lab 20.01: Capstone Build

A three-tier shop on a three-node kind cluster called `cap1`:
- an nginx frontend
- a small API (a script on `postgres:15-alpine`, for `psql`)
- PostgreSQL in a StatefulSet with a 1Gi PersistentVolumeClaim

It sits behind a platform-owned Gateway (Gateway API v1.7.0 with Traefik 3.8) on a MetalLB address, with default-deny NetworkPolicies, probes, requests, a PDB and a generated database Secret. Then it's tested end to end.

## What it needs

- Linux with Docker, plus `jq`, `curl` and `openssl`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/). I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `postgres:15-alpine`, `alpine:latest`, `traefik:v3`, the MetalLB v0.16.2 images and `kindest/node:v1.37.0`. The MetalLB and Gateway API manifests are included in `k8s/`.
- No host ports are published. The LoadBalancer address lives on the local kind Docker network, and `shop.example.test` is only sent as a Host header. The database password is random, generated each run, and stays in the cluster and `work/`.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 8 minutes
./verify.sh    # 21 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## What I measured (3 runs, 21/21 each)

| Step | Result |
|---|---|
| 1. deploy | Gateway Programmed, HTTPRoute Accepted, PVC `data-db-0` Bound; ready db=1 api=2 frontend=2; every container has CPU and memory requests |
| 2. end to end | page "shop frontend"; `/api/health` ok; `/api/visits` rises by exactly 1 per request; 10 health checks answered by 2 API pods |
| 3. persistence | after deleting `db-0`, the count continues above its previous value |
| 4. closed paths | from another namespace to db, API and frontend: blocked; frontend to db: blocked; frontend to the internet: blocked; `PGPASSWORD` in the API only |
| 5. rolling update | 60 requests through the gateway during the frontend rollout, 0 failed; revision 2; PDB allows 1 disruption |

## Try next

- Add HTTPS to the Gateway with cert-manager (lesson 11.05).
- Scale the API to zero and see what the frontend returns.
- Delete the frontend-to-API policy and watch the page break.
- Put the manifests in git and deploy them with the reconciler from lesson 19.03.
