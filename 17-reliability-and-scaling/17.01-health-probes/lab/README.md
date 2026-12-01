# Lab 17.01: Health Probes

Liveness, readiness and startup probes on a one-node kind cluster, using nginx:alpine. The lab covers:
- a liveness probe restarting a broken container
- a readiness probe taking a pod out of its Service and putting it back, without a restart
- readiness stalling a broken rolling update
- a slow starter that its liveness probe keeps killing, fixed with a startup probe

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 3 minutes
./verify.sh    # 28 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `liveness.yaml`: pod `live`, with an httpGet liveness probe on `/` (period 2 s, threshold 3)
- `readiness.yaml`: Deployment `web` (2 replicas, exec readiness probe on `/tmp/ready`) and Service `web`
- `broken-release.yaml`: a patch that stops creating `/tmp/ready`
- `slow-start.yaml`: `slow-no-startup` (liveness only) and `slow-with-startup` (startup probe allowing up to 60 s). Both sleep 20 s before nginx starts.

## What I measured (3 runs, 28/28 each)

| Step | Result |
|---|---|
| 1. liveness | After `index.html` was deleted, `/` answered 403. The container was restarted after 6–7 s, with restartCount 1 and last state Completed, and `index.html` was back. The events read `HTTP probe failed with statuscode: 403` and `failed liveness probe, will be restarted`. |
| 2. readiness | With `/tmp/ready` removed, ready endpoints went from 2 to 1 within 3 s. The pod was Ready=False but still Running, had 0 restarts and still served. With the file back, there were 2 ready endpoints again within 3 s. |
| 3. rollout | For the broken release, `rollout status` timed out. There were 3 pods, the new one never became Ready, and the Service kept 2 ready endpoints. After `rollout undo` there were 2 pods, both ready. |
| 4. slow start | With liveness only, the pod was restarted 2+ times (`connection refused`). With a startup probe, it was Ready after 23 s with 0 restarts, and still had 0 restarts 30 s later. |
