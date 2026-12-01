# Lab 09.02: ReplicaSets and Deployments

A three-node kind cluster and a close look at the controllers that keep pods running: a bare ReplicaSet (self-healing, label adoption, template changes), then a Deployment (its ReplicaSet and the pod-template-hash, scaling and which pods go first, the Deployment's authority over its ReplicaSet, and cascading versus orphan deletion).

## What it needs

- Linux with Docker, plus `jq` and `bc`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `nginx:alpine` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them).
- No ports are published. The lab writes its own kubeconfig to `work/kubeconfig`.

## Run it

```bash
./lab.sh       # about 2.5 minutes
./verify.sh    # 27 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `kind.yaml`: one control-plane node and two workers
- `replicaset.yaml`: ReplicaSet `rs-demo`, 3 replicas, env COLOR=blue
- `stray-pod.yaml`: a bare pod carrying the ReplicaSet's label
- `deployment.yaml`: Deployment `web`, 3 replicas with a readiness probe

## What I measured (3 runs, 27/27 each)

| Step | Result |
|---|---|
| 1. ReplicaSet | 3 pods named rs-demo-xxxxx, owned by ReplicaSet/rs-demo; two deleted pods replaced in 3–11 s (slower runs shared the CPU with video rendering) |
| 2. adoption | the stray pod was acquired, the ReplicaSet was over its count, and the stray was the pod deleted; 3 pods remained |
| 3. template | after changing COLOR to green, the existing pods still said blue; only a replacement pod said green |
| 4. Deployment | ReplicaSet named web-&lt;pod-template-hash&gt;; pods carry the hash label; pod → ReplicaSet → Deployment; Available=True, Progressing=True; pods on both workers |
| 5. scaling | 6 ready in 2–10 s; scaling back to 3 kept the 3 original pods; the pod annotated with pod-deletion-cost=-100 was removed first |
| 6. authority | scaling the ReplicaSet to 5 was reverted to 3; deleting the ReplicaSet brought it back with the same name and 3 ready pods in 2–11 s |
| 7. deletion | `--cascade=orphan` left the ReplicaSet (no owner) and 3 pods; re-applying the Deployment adopted it again (still 1 ReplicaSet); a normal delete removed everything |

## Experiment

- `kubectl get rs,pods -w` in one terminal while scaling in another.
- Create two Deployments whose selectors overlap and watch them fight.
- Give three pods different `controller.kubernetes.io/pod-deletion-cost` values and predict the scale-down order.
