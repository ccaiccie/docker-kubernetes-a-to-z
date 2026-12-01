# Lab 10.02: Services, ClusterIP and NodePort

A Service on a three-node kind cluster: the virtual cluster IP and its EndpointSlices, load spreading, an address that survives pod replacement, readiness and scaling (down to zero), discovery by environment variables and DNS, a Service without a selector pointing outside the cluster, and NodePort.

## What it needs

- Linux with Docker, plus `jq`, `python3` and `curl`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them).
- Port 8192 free on 127.0.0.1: kind maps it to NodePort 30080 on the control-plane node. Nothing else is published. The lab writes its own kubeconfig to `work/kubeconfig`.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 46 checks against results.txt
./cleanup.sh   # deletes the cluster, the svc-outside container and work/
```

## Files in k8s/

- `kind.yaml`: one control plane (with the 127.0.0.1:8192 → 30080 mapping), two workers
- `early.yaml`: a pod created before the Service exists
- `web.yaml`: Deployment `web` (3 nginx pods on port 8080 named `http`, answering with their pod name, Ready only while `/healthz` exists), Service `web` (port 80 → targetPort `http`), and pod `client`
- `external.yaml`: Service `ext` without a selector, and EndpointSlice `ext-1` (managed-by `staff`) pointing at a container outside the cluster
- `nodeport.yaml`: `web-np` (nodePort 30080) and `web-np-auto` (port chosen by the control plane)

## What I measured (3 runs, 46/46 each)

| Step | Result |
|---|---|
| 1. ClusterIP | type ClusterIP by default; cluster IP inside 10.96.0.0/16 and on no node interface; one EndpointSlice, managed by `endpointslice-controller.k8s.io`, port `http/8080`, 3 ready endpoints = the pod IPs |
| 2. spreading | 300 requests reached all 3 pods (least busy pod 29–32%); the cluster IP gave no ping reply; after a rollout restart every pod IP was new, the cluster IP unchanged and the slice up to date |
| 3. readiness, scaling | removing `/healthz`: pod still Running and listed, `ready=false, serving=false, terminating=false`, 0 of 150 requests; 5 replicas → 5 endpoints; 0 replicas → 0 endpoints and `connection refused` |
| 4. discovery | `WEB_SERVICE_HOST`/`_PORT` and `WEB_PORT=tcp://…:80` in a pod created after the Service, none in the pod created before; `web`, `web.default` and `web.default.svc.cluster.local` resolve; from another namespace only the qualified name |
| 5. no selector | no controller slices; our slice made `http://ext` reach a container outside the cluster |
| 6. NodePort | 30080 as requested plus a cluster IP; the automatic port came from 30086-32767; all 3 nodes answered (the control plane runs no web pod); 127.0.0.1:8192 answered; pods saw a node address, not the client; a duplicate and an out-of-range nodePort were rejected; the cluster IP was unreachable from outside |

## Experiment

- Break the selector (`app: wbe`) and look at the EndpointSlice.
- Add `sessionAffinity: ClientIP` to `web` and repeat step 2 (next lesson explains it).
- Change the pods' `containerPort` to 9090 and notice the Service doesn't need to change.
