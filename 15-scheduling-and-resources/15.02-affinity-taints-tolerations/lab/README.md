# Lab 15.02: Affinity, Taints and Tolerations

This lab controls where pods run on a kind cluster with a control plane and three workers:
- `sched-worker`: zone-a, `disktype=ssd`
- `sched-worker2`: zone-a
- `sched-worker3`: zone-b

It covers the control-plane taint, nodeSelector, required and preferred node affinity, pod anti-affinity and affinity, NoSchedule and NoExecute taints with `tolerationSeconds`, and topology spread constraints.

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published. The zones are just node labels.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 29 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `kind.yaml`: the four nodes and their labels
- `plain.yaml`: a Deployment with 6 replicas and no placement rules
- `node-selector.yaml`: `ssd-pod` (`disktype: ssd`) and `nvme-pod` (`disktype: nvme`, which matches no node)
- `required-affinity.yaml`: Deployment `zone-a` (4 replicas, zone In [zone-a])
- `preferred-affinity.yaml`: `prefer-ssd` and `prefer-nvme`, each with weight 100
- `anti-affinity.yaml`: Deployment `web`, at most one pod per hostname (required)
- `pod-affinity.yaml`: `cache`, on the same hostname as `ssd-pod` (required)
- `toleration.yaml`: `gpu-job`, which tolerates `dedicated=gpu:NoSchedule` and selects sched-worker3
- `noexecute.yaml`: `victim`, `patient` (`tolerationSeconds: 20`) and `stayer`, all on sched-worker2
- `spread.yaml`: Deployment `spread`, maxSkew 1 by zone, DoNotSchedule

## What I measured (3 runs, 29/29 each)

| Step | Result |
|---|---|
| 1. control plane | It has the `node-role.kubernetes.io/control-plane:NoSchedule` taint. Of 6 plain replicas, 0 landed on it, and all 3 workers were used. |
| 2. nodeSelector | `ssd-pod` landed on sched-worker. `nvme-pod` stayed Pending: `didn't match Pod's node affinity/selector`. |
| 3. node affinity | All `zone-a` replicas went to sched-worker and sched-worker2. `prefer-ssd` landed on sched-worker, and `prefer-nvme` ran anyway. After sched-worker2 was relabelled zone-b, all 4 replicas kept running. |
| 4. pod (anti-)affinity | One `web` replica per worker. The 4th replica stayed Pending (`didn't match pod anti-affinity rules`). `cache` landed on the same node as `ssd-pod`. |
| 5. NoSchedule | With sched-worker3 tainted `dedicated=gpu:NoSchedule`, 0 plain replicas landed there. `gpu-job` ran there. |
| 6. NoExecute | With `maintenance=true:NoExecute`, `victim` was evicted within 1 s. `patient` was still Running at 5 s and evicted at 21–22 s. `stayer` stayed. |
| 7. spread | 6 replicas split 3/3. With zone-b cordoned and 8 replicas, 7 ran and 1 stayed Pending (`didn't match pod topology spread constraints`). After uncordon it was 4/4, and 9 replicas gave skew 1. |
