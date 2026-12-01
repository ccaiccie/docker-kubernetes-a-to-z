# Lab 09.05: StatefulSets

A StatefulSet on a three-node kind cluster, with kind's built-in local-path storage: ordered start-up and ordinal names, a DNS name per pod from a headless Service, a persistent volume per replica, what survives a pod deletion and a scale-down, partitioned rolling updates, Parallel pod management, and the PVC retention policy.

## What it needs

- Linux with Docker, plus `jq` and `bc`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them).
- No ports are published. The lab writes its own kubeconfig to `work/kubeconfig`.

## Run it

```bash
./lab.sh       # about 4.5 minutes
./verify.sh    # 29 checks against results.txt
./cleanup.sh   # deletes the cluster (and every volume) and work/
```

## Files in k8s/

- `statefulset.yaml`: headless Service `web`, StatefulSet `web` (3 replicas, a 64Mi volume each; each pod records its first boot and a boot counter on its own volume and serves them with nginx), and a `client` pod
- `parallel.yaml`: StatefulSet `fast` with `podManagementPolicy: Parallel` and `persistentVolumeClaimRetentionPolicy.whenDeleted: Delete`

## What I measured (3 runs, 29/29 each)

| Step | Result |
|---|---|
| 1. start-up | pods web-0, web-1, web-2, created in that order, each only after the previous one was Ready; PVCs data-web-0..2 Bound (StorageClass standard); the headless Service returns all 3 pod IPs and each pod has its own DNS name |
| 2. delete web-1 | back with the same name and the same PVC; first-boot unchanged, boots 1 → 2; new IP, and its DNS name followed it |
| 3. scale 3 → 1 → 3 | web-2 removed first, then web-1; all 3 PVCs kept; scaling up reattached them (web-2's data intact) |
| 4. partition | partition 2 updated only web-2; partition 0 then updated web-1 and web-0, highest ordinal first; web-0 restarted on its own volume (boots=2) |
| 5. Parallel & retention | `fast` pods created within about a second; deleting `fast` (whenDeleted: Delete) removed its PVCs; deleting `web` (default Retain) kept its 3 PVCs, still Bound |

## Experiment

- Re-apply `statefulset.yaml` after the lab: the pods pick up their old volumes.
- Set `whenScaled: Delete` and scale down.
- Set a partition larger than the number of replicas and change the template.
