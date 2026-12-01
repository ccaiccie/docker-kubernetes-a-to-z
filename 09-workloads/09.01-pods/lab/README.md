# Lab 09.01: Pods

A close look at pods on a single-node kind cluster: two containers sharing a network and a volume, the pause sandbox behind them, init containers (one waiting for a Service, one failing), classic versus native sidecars in a Job, the three restart policies, what you can't change in a running pod, and an ephemeral debug container.

## What it needs

- Linux with Docker, plus `jq` and `bc`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them).
- No ports are published. The lab writes its own kubeconfig to `work/kubeconfig`.

## Run it

```bash
./lab.sh       # about 4 minutes (it waits for restarts and back-offs)
./verify.sh    # 39 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `two-containers.yaml`: pod `duo`, nginx plus a writer sharing an emptyDir
- `init.yaml`, `db-service.yaml`: two init containers; the second waits for the Service `pod-db`
- `init-fails.yaml`: an init container that exits 1
- `jobs-sidecar.yaml`: the same Job with a classic sidecar and with a native sidecar (`initContainers` + `restartPolicy: Always`); the sidecar traps SIGTERM
- `restart-policies.yaml`: a failing and a succeeding command under Always, OnFailure and Never

## What I measured (3 runs, 39/39 each)

| Step | Result |
|---|---|
| 1. two containers | 2/2 ready, one pod IP, same hostname; the writer reached nginx on localhost and got its own file back; one sandbox (pause:3.10) holding two containers |
| 2. init containers | while waiting for the Service: `Init:1/2`, phase Pending, make-config terminated, wait-for-db running, app waiting (PodInitializing); Ready about 6 s after the Service was created; the app read the init container's file. A failing init container: `Init:Error`, then `Init:CrashLoopBackOff`, retried, app never started |
| 3. sidecars in Jobs | native: Job succeeded in 7–8 s, pod Succeeded, sidecar shipped all 3 lines. Classic: main terminated but the pod stayed 1/2 and the Job never completed |
| 4. restart policies | Always: both the failing and the succeeding container restarted (≥ 2 in 40 s); OnFailure: only the failing one; Never: Failed (exit 3) and Succeeded |
| 5. immutability | changing a container's command: Forbidden; changing its image: allowed |
| 6. kubectl debug | ephemeral container `dbg` listed nginx's processes; the pod stayed 2/2 |

Without the SIGTERM trap in the sidecar, the native-sidecar Job took about 49 s (the 30 s grace period).

## Experiment

- Add a third container to `duo` that reads the same file.
- Change the native sidecar back to a regular container and watch the Job hang.
- Remove the `trap` from the sidecar command and time the Job.
