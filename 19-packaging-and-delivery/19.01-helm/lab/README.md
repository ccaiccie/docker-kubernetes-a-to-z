# Lab 19.01: Helm

Helm 4 with a small local chart (`chart/web`: a ConfigMap, a Deployment and a Service), on a two-node kind cluster. The lab covers:
- lint and template without a cluster
- install, where Helm stores the release, and server-side apply
- an upgrade with a values file, which rolls pods through a checksum annotation
- a failing upgrade with `--rollback-on-failure`
- a manual rollback
- uninstall

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation), [kubectl](https://kubernetes.io/docs/tasks/tools/) and [Helm v4](https://helm.sh/docs/intro/install/). I used kind v0.33.0, kubectl v1.37.3 and Helm v4.3.2.
- Images: `nginx:alpine` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them. The chart is local, so nothing is downloaded from a chart repository.
- No ports are published. Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 27 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## What I measured (3 runs, 27/27 each)

| Step | Result |
|---|---|
| 1. no cluster | lint ok; template: ConfigMap, Deployment, Service; `--set replicaCount=2` → 2; `-f values-prod.yaml` → "hello from prod" |
| 2. install | deployed rev 1, NOTES rendered, 1 ready; Secret `sh.helm.release.v1.demo.v1` (helm.sh/release.v1); managedFields `helm:Apply` |
| 3. upgrade | rev 2, 3 ready, GREETING "hello from prod", checksum changed; `helm get values` shows only the user values |
| 4. failing upgrade | image tag does-not-exist, `--wait --timeout 45s --rollback-on-failure`: non-zero exit after the timeout; history 1,2 superseded, 3 failed, 4 deployed; image back to nginx:alpine, 3 ready |
| 5. rollback | `helm rollback demo 1` → rev 5, 1 replica, "hello"; 5 release Secrets |
| 6. uninstall | objects 0, release Secrets 0, namespace still Active |
