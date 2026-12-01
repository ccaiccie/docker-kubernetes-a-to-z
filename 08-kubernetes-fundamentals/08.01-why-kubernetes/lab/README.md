# Lab 08.01: Why Kubernetes

The same small web app, run by hand with Docker and then on a three-node Kubernetes cluster (kind). The lab crashes, deletes, scales, updates and finally switches off a whole node, and measures what happens.

## What it needs

- Linux with Docker, plus `curl`, `jq` and `bc`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `golang:alpine`, `alpine:latest` and the kind node image `kindest/node:v1.37.0` (about 370 MB compressed). They're pulled if missing, and removed by cleanup only if the lab pulled them. The lab builds `why-app:v1` and `why-app:v2`.
- Ports 8181–8183 free on 127.0.0.1 (step 1 only).

The lab writes its own kubeconfig to `work/kubeconfig`. It never touches `~/.kube/config`.

## Run it

```bash
./lab.sh       # about 5–6 minutes
./verify.sh    # 25 checks against results.txt
./cleanup.sh   # deletes the cluster, the images it built and work/
```

The cluster keeps running after `lab.sh`, so you can explore it:

```bash
export KUBECONFIG=$PWD/work/kubeconfig
kubectl get nodes
kubectl get pods -o wide
```

## Files

- `app/`: a tiny Go web app that answers with its version, pod name and node, plus `/healthz` and `/crash`
- `k8s/kind.yaml`: one control-plane node and two workers
- `k8s/app.yaml`: a Deployment (3 replicas, readiness probe, a 3 s preStop pause, 10 s node-failure tolerations), a Service, and a client pod on the control-plane node

## What I measured (3 runs, 25/25 each)

| Step | Result |
|---|---|
| 1. by hand | 3 containers answer; one crashes (exit 1); 10 s later 2 running, 2 answer |
| 2. cluster | 3 Ready nodes, Kubernetes v1.37.0, created in 53–54 s |
| 3. apply | 3 replicas ready in 2.4–3.5 s, spread over both workers; all 3 pods answer |
| 4. self-healing | deleted pod replaced in 1.4–1.8 s; crashed process restarted by the kubelet (restart count 1, last exit 1) in ~1.8 s |
| 5. scaling | 6 replicas ready in 1.5–2.3 s, then back to 3 |
| 6. rolling update | v1 → v2 in 3.1–3.9 s; 250 requests during the update, 0 failed |
| 7. node failure | the node holding 1–2 app pods was stopped: NotReady after 45–51 s; 3 ready replicas on healthy nodes after 56–63 s; the node rejoined as Ready |

Without the preStop pause, an earlier run had 1 failed request in 250 during the rolling update.

## Experiment

- Delete two pods at once and watch `kubectl get pods -w`.
- Scale to 10 replicas.
- Remove the two short tolerations from `k8s/app.yaml` and time a node failure with the 300-second default.
