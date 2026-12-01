# Lab 15.03: ResourceQuota and LimitRange

Namespace budgets on a one-node kind cluster, in a namespace called `team-a`. The lab covers:
- a quota that demands requests and limits
- a LimitRange that supplies defaults and bounds
- a Deployment that runs out of quota
- an object-count quota
- lowering a quota below current use
- a quota scoped to a PriorityClass

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 2 minutes
./verify.sh    # 25 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `namespace.yaml`: `team-a`
- `quota.yaml`: ResourceQuota `compute`:
  - requests: 1 CPU, 1Gi
  - limits: 2 CPU, 2Gi
  - 6 pods and 2 Services
- `limitrange.yaml`: LimitRange `container-defaults`:
  - default request: 100m / 128Mi
  - default limit: 500m / 256Mi
  - max: 1 CPU / 512Mi
  - min: 50m / 32Mi
- `bare-pod.yaml`: a pod with no resources
- `greedy-pod.yaml`: a pod with a CPU limit of 2
- `request-only-pod.yaml`: a pod with a 700m CPU request and no limit
- `app.yaml`: Deployment `app`, 4 replicas at 250m / 128Mi each
- `priority.yaml`: PriorityClass `high` and, in namespace `team-b`, quota `no-high-priority` (0 pods with that class)
- `vip-pod.yaml`: a pod that uses priority class `high`

## What I measured (3 runs, 25/25 each)

| Step | Result |
|---|---|
| 1. quota | The bare pod was Forbidden: `failed quota: compute: must specify limits.cpu for: app; limits.memory for: app; requests.cpu for: app; requests.memory for: app`. |
| 2. LimitRange | The bare pod was accepted. It got requests 100m/128Mi and limits 500m/256Mi, the LimitRanger annotation and the Burstable class. The quota showed 100m / 500m / 1 pod used. |
| 3. bounds | `greedy` was rejected: `maximum cpu usage per Container is 1, but limit is 2`. `request-only` was rejected: `must be less than or equal to cpu limit`. |
| 4. Deployment | 3/4 replicas, with ReplicaFailure (FailedCreate). The ReplicaSet event read `exceeded quota: compute, requested: requests.cpu=250m, used: requests.cpu=850m, limited: requests.cpu=1`. |
| 5. counts | The third Service was rejected: `exceeded quota: compute, requested: services=1, used: services=2, limited: services=2`. |
| 6. lowering | After lowering pods to 2, 4 pods kept running (used 4 of 2). After scaling down to 3 pods, a new pod got `exceeded quota … used: pods=3, limited: pods=2`. |
| 7. scoped quota | In `team-b`, the `vip` pod was rejected: `exceeded quota: no-high-priority, requested: pods=1, used: pods=0, limited: pods=0`. A pod without the class was accepted. |
