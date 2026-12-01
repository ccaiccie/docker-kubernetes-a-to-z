# Lab 14.01: Volumes in Pods

Pod-level volumes on a two-node kind cluster: the container filesystem vs an emptyDir, where an emptyDir lives and when it's deleted, sharing between containers, `medium: Memory`, `sizeLimit` eviction, hostPath on two nodes (and what it exposes), and a projected volume.

## What it needs

- Linux with Docker, plus `jq` and `python3`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them).
- No ports are published. hostPath pods only touch directories inside the kind node containers, never your machine. Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 5 minutes
./verify.sh    # 32 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `scratch.yaml`: one container, an emptyDir at /cache
- `shared.yaml`: writer (alpine) + web (nginx, read-only) sharing an emptyDir
- `memory.yaml`: `medium: Memory` with a 64Mi container memory limit
- `sizelimit.yaml`: a 10Mi `sizeLimit`, 20 MiB written
- `hostpath.yaml`: the same hostPath on two nodes, a `type: File` for a missing path, and a read-only peek at the kubelet's PKI directory and containerd socket (the lab only counts what it sees)
- `projected.yaml`: ConfigMap + Secret + downwardAPI + serviceAccountToken (audience `demo-audience`, 600 s)

## What I measured (3 runs, 32/32 each)

| Step | Result |
|---|---|
| 1. restart | after a container restart, /tmp/note gone, /cache/note kept; the emptyDir is under /var/lib/kubelet/pods/UID/volumes/kubernetes.io~empty-dir on the node's ext4 disk, deleted with the pod; a new pod with the same name starts empty |
| 2. sharing | nginx served the writer's changing file through a read-only mount |
| 3. memory | tmpfs; 30 MiB fine; 100 MiB killed the container, and restarts then failed (out of memory) until the pod was deleted |
| 4. sizeLimit | Evicted after 49–58 s: `Usage of EmptyDir volume "cap" exceeds the limit "10Mi".` |
| 5. hostPath | data on the worker, not on the other node; kept after the pod was deleted; type File for a missing path → FailedMount; 4 kubelet cert/key files and the containerd socket visible |
| 6. projected | mode, api-key, labels, cpu-limit-millicores (250), token (aud demo-audience, 600 s); a label change reached the file within a second |
