# Lab 14.02: PersistentVolumes, Claims and StorageClasses

Persistent storage on a three-node kind cluster:
- a static PV that an admin creates, and a claim that binds to it
- the default StorageClass and how `WaitForFirstConsumer` works
- how a local volume pins its pod to one node
- what the requested size does and doesn't do
- PVC in-use protection and ReadWriteOncePod
- the Delete and Retain reclaim policies, including reusing a Released PV

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published. Every volume is a directory inside the kind node containers, never on your machine.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 5 minutes
./verify.sh    # 54 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `kind.yaml`: 1 control plane and 2 workers (`pv-worker`, `pv-worker2`)
- `manual-class.yaml`: a StorageClass with `kubernetes.io/no-provisioner`, Immediate binding and Retain
- `static-pv.yaml`: a 1Gi `local` PV at /mnt/disks/vol1, with node affinity to `pv-worker`
- `static-claim.yaml`: a 500Mi claim in class manual
- `too-big.yaml`: a 5Gi claim in class manual
- `static-user.yaml`: a pod that mounts static-claim
- `no-class.yaml`: claim `data` with no class, and claim `empty-class` with class `""`
- `writer.yaml`: a pod that writes to `data`, pinned to `pv-worker`
- `reader-other-node.yaml`: a pod that uses `data`, pinned to `pv-worker2`
- `reader.yaml`: a pod that uses `data`, with no node choice
- `rwop.yaml`: claim `solo` (ReadWriteOncePod) and pod `solo-1`
- `rwop-second.yaml`: pod `solo-2`, on the same node
- `keep-class.yaml`: class `keep` (local-path with Retain), claim `kept` and a pod that uses it

## What I measured (3 runs, 54/54 each)

| Step | Result |
|---|---|
| 1. kind defaults | One class, `standard`: the default, provisioner `rancher.io/local-path`, WaitForFirstConsumer, Delete, no expansion. The provisioner pod was Running and writes to /var/local-path-provisioner. 0 CSI drivers, 0 PVs. |
| 2. static | The PV was Available. The 500Mi claim bound to the 1Gi PV and got 1Gi, and the PV's claimRef was `default/static-claim`. The 5Gi claim stayed Pending (`no volume plugin matched name: kubernetes.io/no-provisioner`). The pod landed on pv-worker. |
| 3. dynamic | The class was left out of `data`, so `standard` was filled in. `""` stayed empty (FailedBinding). `data` was Pending with "waiting for first consumer" and no PV existed. Once the writer pod existed, it was bound in 18–19 s. The PV was named `pvc-<claim UID>`, provisioned by local-path, used reclaim Delete and a hostPath directory, and had node affinity to pv-worker. |
| 4. node pinning | A pod forced onto pv-worker2 got `didn't match PersistentVolume's node affinity`. A pod with no node choice went to pv-worker. Two pods on one node shared the RWO claim. |
| 5. size | 50 MiB written into a 10Mi claim. The resize was refused (`only dynamically provisioned pvc can be resized ...`). |
| 6. protection | The claim deleted while in use was Terminating with `kubernetes.io/pvc-protection`. After the pods were deleted, the claim, the PV (within 3–4 s) and the directory on the node were all gone. |
| 7. RWOP | The second pod was Pending (`... ReadWriteOncePod access mode already in-use by another pod`), and ran once the first pod was deleted. |
| 8. Retain | The PV was Released with its data kept. A new claim didn't bind to the Released PV. Once claimRef was removed, it bound in 5–15 s, and the new owner saw the old file. |
