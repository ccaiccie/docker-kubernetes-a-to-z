# Lab 17.03: Disruptions and Availability

This lab uses a kind cluster with one control plane and three workers. It covers:
- a PodDisruptionBudget guarding node drains
- two rolling updates of a slow-starting app, measured under live traffic at 10 requests a second: one naive, one careful

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published. The test traffic stays inside the cluster.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 5 minutes
./verify.sh    # 15 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

`work/naive.log` and `work/careful.log` keep one OK or FAIL line per request.

## Files in k8s/

- `web.yaml`: Deployment `web` (3 replicas, at most one per node, with a readiness probe) and PDB `web` (`minAvailable: 2`)
- `naive.yaml`: Deployment and Service `naive`:
  - maxUnavailable 1, maxSurge 0
  - no readiness probe and no preStop
  - grace period 5 s
- `careful.yaml`: Deployment and Service `careful`:
  - maxUnavailable 0, maxSurge 1
  - readiness probe and a preStop sleep of 5 s
  - grace period 30 s
- `client.yaml`: the pod that sends the traffic

For both rollouts, the new version waits 5 s before nginx listens (`DELAY=5`).

## What I measured (3 runs, 15/15 each)

| Step | Result |
|---|---|
| 1. PDB | The PDB started at healthy 3, allowed 1. The first drain succeeded, and the replacement stayed Pending (healthy 2, allowed 0). The second drain was blocked (`Cannot evict pod as it would violate the pod's disruption budget`) while 2 replicas kept running. After uncordon the PDB was back to healthy 3, allowed 1, and the second drain succeeded. |
| 2. naive rollout | 408–420 requests during the rollout, 50–63 of them failed (failures in every run) |
| 3. careful rollout | 559–561 requests during the rollout, 0 failed in every run |
