# Lab 09.03: Rolling updates and rollbacks

Every rollout runs under constant traffic (a client pod sends 10 requests a second), and the lab samples the number of pods and available replicas three times a second. It compares three rolling-update settings, reads the rollout history, ships a broken release, rolls back twice, batches two changes with pause/resume, and measures the Recreate strategy.

## What it needs

- Linux with Docker, plus `jq` and `bc`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `golang:alpine`, `alpine:latest` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them). The lab builds `roll-app:v1`, `roll-app:v2` and `roll-app:broken` (label `course.lab=roll`).
- No ports are published. The lab writes its own kubeconfig to `work/kubeconfig`.

## Run it

```bash
./lab.sh       # about 6 minutes
./verify.sh    # 27 checks against results.txt
./cleanup.sh   # deletes the cluster, the roll-app images and work/
```

## Files

- `app/`: a tiny Go server that answers with its version; the `broken` build's /healthz always returns 503
- `k8s/app.yaml`: Deployment `roll` (4 replicas, readiness probe, 3 s preStop pause, progressDeadlineSeconds 30), Service `roll`, and a `client` pod

## What I measured (3 runs, 27/27 each)

| Step | Result |
|---|---|
| 1. default (25%/25%) | at most 5 pods, at least 3 available; 200 requests, 0 failed, v1 then v2; a new ReplicaSet and the old one kept at 0 |
| 2. maxSurge 1 / maxUnavailable 0 | at most 5 pods, never fewer than 4 available; 0 failed |
| 3. maxSurge 0 / maxUnavailable 1 | never more than 4 pods, at least 3 available; 0 failed |
| 4. history | 4 revisions with their change-cause annotations |
| 5. broken release | one unready pod, the four v2 pods kept serving; 450 requests, 0 failed, all v2; `rollout status` exited 1 after ~30 s: "exceeded its progress deadline"; Progressing=False, ProgressDeadlineExceeded |
| 6. rollback | `rollout undo` back to v2 in 0.5–1.3 s (revision 6), 0 failed; `--to-revision=1` back to v1, 0 failed; 5 ReplicaSets in total (reused) |
| 7. pause/resume | two changes while paused: no new ReplicaSet; after resume: one new ReplicaSet with both changes |
| 8. Recreate | availability dropped to 0 and 5 of 200 requests failed in every run |

## Experiment

- Set `maxSurge: 100%` and compare the bounds.
- Remove the preStop pause and count failed requests.
- Make the broken build crash on start instead of failing readiness.
