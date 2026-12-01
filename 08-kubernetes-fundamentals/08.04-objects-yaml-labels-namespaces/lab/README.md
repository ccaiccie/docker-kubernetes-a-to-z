# Lab 08.04: Objects, YAML, labels and namespaces

What a Kubernetes object really is: the four fields you write, the status and metadata the cluster adds, spec versus status, how the API server validates what you send, labels and every kind of selector, how selectors drive Services and ReplicaSets, annotations, and namespaces (including DNS across namespaces and deleting a namespace).

## What it needs

- Linux with Docker, plus `jq` and `bc`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them).
- No ports are published. The lab writes its own kubeconfig to `work/kubeconfig`.

## Run it

```bash
./lab.sh       # about 1.5 minutes
./verify.sh    # 47 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `deployment.yaml`: a commented Deployment showing apiVersion, kind, metadata and spec
- `bad-noversion.yaml`, `bad-typo.yaml`: two broken manifests
- `shop-pods.yaml`: six labelled pods (app, tier, env) for practising selectors
- `shop-service.yaml`: a Service that selects `app=shop,tier=web`
- `namespaced.yaml`: a Deployment and Service applied into two namespaces

## What I measured (3 runs, 47/47 each)

| Step | Result |
|---|---|
| 1. anatomy | you write apiVersion, kind, metadata, spec (23 lines); the live object adds status (65 lines of YAML). The server added uid (a UUID), resourceVersion, generation and creationTimestamp, plus defaults: RollingUpdate, revisionHistoryLimit 10, progressDeadlineSeconds 600, restartPolicy Always, dnsPolicy ClusterFirst. managedFields are hidden unless you ask for them |
| 2. spec vs status | spec.replicas 3, status ready/available 3; generation 1/1 → 2/2 after scaling; resourceVersion changes on every write |
| 3. validation | no apiVersion → "apiVersion not set"; `replica:` typo → `unknown field "spec.replica"`, nothing created; with `--validate=ignore` the typo is silently dropped and replicas defaults to 1 |
| 4. selectors | app=shop 6 · tier=web 2 · app=shop,env=prod 3 · tier!=db 5 · tier in (web,api) 4 · env notin (prod) 3 · env 5 · !env shop-cache |
| 5. selectors at work | the Service had 2 endpoints, 1 after relabelling a pod, 2 again after restoring it. Relabelling a Deployment pod made the ReplicaSet create a replacement; the relabelled pod kept running with no owner |
| 6. annotations | yours plus `kubectl.kubernetes.io/last-applied-configuration` and `deployment.kubernetes.io/revision`; selecting by an annotation key finds nothing |
| 7. namespaces | a new kind cluster has default, kube-node-lease, kube-public, kube-system, local-path-storage. The same name works in two namespaces. `web` resolves in the pod's own namespace, `web.obj-prod` reaches the other one, and HTTP across namespaces works (no isolation by default). 34 namespaced and 37 cluster-scoped resource types. Deleting obj-prod took ~11 s and removed all 4 objects in it; obj-dev was untouched |

## Experiment

- `kubectl get deploy obj-web -o yaml --show-managed-fields`
- `kubectl get pods -l 'tier in (web,api),env=prod'`
- `kubectl label namespace obj-dev team=blue` then `kubectl get ns -l team=blue`
