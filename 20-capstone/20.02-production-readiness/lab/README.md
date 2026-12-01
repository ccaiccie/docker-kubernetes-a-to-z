# Lab 20.02: Production Readiness

The same nginx app deployed twice on a three-node kind cluster called `prod1`: once naively (`k8s/naive.yaml`) and once production-ready (`k8s/ready.yaml`). The lab covers:
- scoring both with `audit.sh`, a fourteen-point checklist
- Pod Security `restricted` rejecting the naive pod
- a `kubectl drain` while both apps serve traffic

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/). I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0`.
- No ports are published. Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 15 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

While the cluster is up, `./audit.sh naive` and `./audit.sh ready` print each check.

## What I measured (3 runs, 15/15 each)

| Step | Result |
|---|---|
| 1. audit | naive 1/14 (only "image tag is not latest"), ready 14/14; ready pods run as uid 101, root filesystem read-only, 2 replicas on 2 nodes, preStop sleep 5 |
| 2. Pod Security | naive pod in the `ready` namespace: `violates PodSecurity "restricted:latest"`; reasons allowPrivilegeEscalation, runAsNonRoot, seccompProfile, unrestricted capabilities |
| 3. drain prod1-worker, 80 requests per app | naive: 62–63 failed, replacement Pending until uncordon; ready: 0 failed, 1 pod evicted, 2 ready afterwards |

## Try next

- Fix `naive.yaml` one item at a time and rerun `./audit.sh naive`.
- Remove the `preStop` hook from `ready.yaml` and drain again.
- Set the PDB to `minAvailable: 2` and watch the drain wait.
- Run the audit against the capstone namespace from lesson 20.01.
