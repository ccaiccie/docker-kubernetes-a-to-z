# Lab 19.03: GitOps by Hand

A local git repository is the source of truth, and a tiny reconciler loop (`reconcile.sh`) applies it every 5 seconds with pruning. It runs on a two-node kind cluster. The lab covers:
- deploying by commit
- self-healing drift
- pruning a file deleted from git
- rolling back with `git revert`
- what happens when the reconciler stops

Argo CD and Flux do this properly. This lab only shows the core loop.

## What it needs

- Linux with Docker, plus `jq` and `git`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/). I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- The repository is created in `work/repo` and never pushed anywhere. No ports are published.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 3 minutes
./verify.sh    # 15 checks against results.txt
./cleanup.sh   # stops the reconciler, deletes the cluster and work/ (including the repo)
```

## What I measured (3 runs, 15/15 each)

| Step | Result |
|---|---|
| 1. first sync | Deployment, Service and ConfigMap applied within seconds of the first commit |
| 2. commit | `replicas: 3` committed → applied in ~5 s, 3 ready |
| 3. drift | manual scale to 1: `kubectl diff -k` exit 1; healed in ~1 s; diff exit 0 |
| 4. prune | configmap.yaml removed from git → `feature-flags` gone in ~6 s |
| 5. revert | `git revert --no-edit HEAD` → back in ~6 s; 4 commits, last `Revert "remove feature flags"` |
| 6. no reconciler | manual scale to 1 stays at 1; the sync log shows a sync every 5 s with 0 errors |
