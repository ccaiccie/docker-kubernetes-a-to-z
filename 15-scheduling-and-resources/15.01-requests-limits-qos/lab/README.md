# Lab 15.01: Requests, Limits and QoS

Requests and limits on a two-node kind cluster:
- the three QoS classes
- what the kernel sees: cgroup files, slices and `oom_score_adj`
- a container that goes over its memory limit (OOMKilled)
- a container that goes over its CPU limit (throttled)
- a pod the scheduler can't place
- in-place resize of a running pod

## What it needs

- Linux with Docker and cgroup v2, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published.
- For about a minute, two busy loops use roughly 1.25 CPU cores. The memory hog is capped at 64 MiB.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 38 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `kind.yaml`: 1 control plane and 1 worker (`res-worker`)
- `qos.yaml`: four pods:
  - `qos-none`: no resources
  - `qos-requests`: requests only
  - `qos-limits-only`: limits only
  - `qos-equal`: requests equal to limits
- `oom.yaml`: `hog`, which runs `tail /dev/zero` under a 64Mi limit
- `cpu.yaml`: two busy loops, `spin-limited` (200m limit) and `spin-free` (no limit)
- `huge.yaml`: `too-big`, which requests 1000 CPUs
- `resize.yaml`: `resizable`. CPU resizes with `NotRequired`, memory with `RestartContainer`.

## What I measured (3 runs, 38/38 each)

| Step | Result |
|---|---|
| 1. QoS | `qos-none` was BestEffort, `qos-requests` Burstable and `qos-equal` Guaranteed. `qos-limits-only` was also Guaranteed, because its requests were copied from its limits (500m / 128Mi). |
| 2. kernel | BestEffort: `memory.max` max, `cpu.max` max, `cpu.weight` 1, `kubepods-besteffort.slice`, oom_score_adj 1000. Burstable (250m/64Mi requests): max, max, weight 35, `kubepods-burstable.slice`, oom_score_adj 998. Guaranteed (500m/128Mi): 134217728, `50000 100000`, weight 59, `kubepods.slice`, oom_score_adj -997. |
| 3. OOMKilled | Reason OOMKilled, exit code 137, repeated restarts and then CrashLoopBackOff. The pod phase stayed Running. |
| 4. throttling | `spin-limited` used 0.20 cores (`cpu.max` was `20000 100000`) and was throttled. `spin-free` used 0.98–1.00 cores and was not throttled. Neither restarted. |
| 5. scheduling | `too-big` stayed Pending: Insufficient cpu. |
| 6. resize | Raising the CPU limit to 400m set `cpu.max` to `40000 100000` with no restart. Raising memory to 128Mi set 134217728 with 1 restart. A plain `kubectl patch` of resources was Forbidden. |
