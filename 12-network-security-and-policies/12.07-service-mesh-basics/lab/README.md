# Lab 12.07: Mutual TLS by Hand

The core of a service mesh, built from parts on a two-node kind cluster. A lab CA issues short-lived certificates as workload identities, and nginx sidecar proxies (declared as native sidecars) do mutual TLS between `frontend` and `backend` while the apps speak plain HTTP to localhost. The backend's sidecar also authorizes callers by certificate identity. An intruder then tries five ways in.

## What it needs

- Linux with Docker, plus `jq` and `openssl`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/). I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- Every key and certificate is created in `work/` and deleted by cleanup. No ports are published.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 3 minutes
./verify.sh    # 14 checks against results.txt
./cleanup.sh   # deletes the cluster, every key and work/
```

## What I measured (3 runs, 14/14 each)

| Step | Result |
|---|---|
| 0. certificates | frontend identity `URI:spiffe://cluster.local/ns/shop/sa/frontend`; lifetime 24 hours |
| 1. native sidecars | `initContainers[0]` with `restartPolicy: Always`, started and ready; the backend app listens only on 127.0.0.1 |
| 2. mTLS | frontend app → `http://127.0.0.1:9000/` → `app=backend caller=CN=frontend`; TLSv1.3 between the pods |
| 3. intruder | no certificate: 400 (`No required SSL certificate was sent`); plain HTTP: 400; app port directly: connection refused; impostor (same CA): 403 `denied: CN=impostor`; rogue CA: 400 |
