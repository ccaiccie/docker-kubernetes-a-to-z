# Lab 09.04: DaemonSets, Jobs and CronJobs

Three workload controllers on a three-node kind cluster: DaemonSets (one pod per node, taints and node selectors), Jobs (completions and parallelism, backoffLimit, activeDeadlineSeconds, ttlSecondsAfterFinished, Indexed completion) and a CronJob (run on demand, on schedule, and suspended).

## What it needs

- Linux with Docker, plus `jq` and `bc`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `alpine:latest` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them).
- No ports are published. The lab writes its own kubeconfig to `work/kubeconfig`.

## Run it

```bash
./lab.sh       # about 6 minutes (it waits for a real scheduled run, then a full minute while suspended)
./verify.sh    # 29 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `daemonsets.yaml`: `node-agent` (workers only), `node-agent-all` (tolerates the control-plane taint), `ssd-agent` (nodeSelector disk=ssd)
- `jobs.yaml`: `batch-parallel` (5 completions, parallelism 2), `batch-fails` (backoffLimit 2), `batch-slow` (activeDeadlineSeconds 10), `batch-ttl` (ttlSecondsAfterFinished 5), `batch-indexed` (4 indexes)
- `cronjob.yaml`: `report`, every minute, concurrencyPolicy Forbid, history 2/1

## What I measured (3 runs, 29/29 each)

| Step | Result |
|---|---|
| DaemonSets | node-agent 2/2 on the two workers; node-agent-all 3/3 including the control plane (taint node-role.kubernetes.io/control-plane:NoSchedule); ssd-agent 0/0 until a worker was labelled disk=ssd, then 1/1 on it 1.1–1.4 s later, and 0 again when the label was removed; deleted pods came back; updateStrategy RollingUpdate, maxUnavailable 1 |
| Jobs | 5 succeeded in 18–20 s, never more than 2 running, 5 pods; batch-fails: 3 pods, Failed/BackoffLimitExceeded; batch-slow: Failed/DeadlineExceeded, no pod left running; batch-ttl deleted itself and its pods; batch-indexed processed shards 0, 1, 2, 3 (completedIndexes 0-3) |
| CronJob | `create job --from=cronjob/report` ran immediately (marked manual); a scheduled Job appeared within a minute, exactly on the minute, owned by CronJob/report; with suspend: true, 0 new Jobs in 65 s |

## Experiment

- Label both workers `disk=ssd`.
- Change `batch-parallel` to `parallelism: 5`.
- Give the CronJob a Job that runs for 90 s and watch Forbid skip the next run.
