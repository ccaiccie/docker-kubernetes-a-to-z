# Lab 18.03: Troubleshooting Pods

A gallery of deliberately broken pods on a one-node kind cluster, with the exact status, reason and event text each one produces. Then `kubectl debug`:
- an ephemeral container in a pod with no shell
- a debug copy of a crashing pod
- a node debugger

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them. The no-shell pod uses `registry.k8s.io/pause:3.10`, which is already inside the kind node (`imagePullPolicy: Never`).
- No ports are published. `bad-registry` points at `registry.invalid`, which can't resolve.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 28 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `crashes.yaml`: three pods:
  - `exits-1`: exits 1 after an error message
  - `no-such-cmd`: its command, `/app/server`, doesn't exist
  - `oom`: memory limit 48Mi, runs `tail /dev/zero`
- `config-errors.yaml`: `missing-secret` (env from a Secret that doesn't exist) and `bad-registry`
- `pending.yaml`: `too-big` (200 CPUs), `wrong-node` (`disktype: nvme`) and `no-volume` (missing PVC)
- `untolerated.yaml`: a pod for the node the lab taints
- `distroless.yaml`: `no-shell`, which runs the pause image

## What I measured (3 runs, 28/28 each)

| Pod | Status | Clue |
|---|---|---|
| exits-1 | CrashLoopBackOff | last state Error, exit 1. `--previous` showed `error: connection refused`, and the waiting message read `back-off … restarting failed container`. |
| no-such-cmd | — | StartError, exit 128: `exec: "/app/server": stat /app/server: no such file or directory` |
| oom | — | OOMKilled, exit 137 |
| missing-secret | CreateContainerConfigError | `secret "db-credentials" not found` |
| bad-registry | ImagePullBackOff | the event shows the `lookup registry.invalid` failure |
| too-big / wrong-node / no-volume / untolerated | Pending | `Insufficient cpu`, then `didn't match Pod's node affinity/selector`, then `persistentvolumeclaim "does-not-exist" not found`, then `untolerated taint(s)` (Running once the taint is removed) |
| no-shell | Running | `exec sh` failed. The ephemeral container `dbg` saw `PID 1: /pause` and the target's filesystem, with 0 restarts. |
| exits-1-debug | Running | a copy whose command is `sleep 3600`. The original kept crashing. |
| node-debugger-… | Running | `/host/etc/kubernetes/manifests/kube-apiserver.yaml` was visible, with hostPID and hostNetwork set to true |
