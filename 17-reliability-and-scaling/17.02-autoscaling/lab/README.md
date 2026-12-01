# Lab 17.02: Autoscaling

Horizontal pod autoscaling on a two-node kind cluster. The lab:
- installs metrics-server v0.9.1
- scales an nginx Deployment up under generated load, and back down when the load stops
- shows an HPA that can't work because its pods have no CPU requests

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images:
  - `registry.k8s.io/metrics-server/metrics-server:v0.9.1` (about 86 MB unpacked)
  - `nginx:alpine`
  - `alpine:latest`
  - `kindest/node:v1.37.0`

  The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published. The load generators run inside the cluster for about a minute and use a couple of CPU cores.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 5 minutes
./verify.sh    # 17 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `metrics-server-v0.9.1.yaml`: the official release manifest, unchanged
- `metrics-server-kind-patch.yaml`: adds `--kubelet-insecure-tls`, because kind's kubelets use self-signed serving certificates. Use it for labs only.
- `web.yaml`: nginx (CPU request 20m), a Service and an HPA:
  - 1 to 6 replicas
  - target 50% CPU utilization
  - scale-down stabilization window of 30 s (the default is 300 s)
- `load.yaml`: 3 pods requesting the web Service in a loop
- `norequests.yaml`: Deployment `bare` with no resources, and an HPA that targets 50% CPU

## What I measured (3 runs, 17/17 each)

| Step | Result |
|---|---|
| 1. metrics | Before the install, `kubectl top` gave `Metrics API not available`. After 31–38 s the APIService was Available, `top nodes` listed 2 nodes and the raw API returned a NodeMetricsList. |
| 2. idle | Utilization was below the 50% target, with 1 replica and AbleToScale True. |
| 3. load | It reached 3 or more replicas within 29–46 s and peaked at 6, the maximum (ScalingLimited True, TooManyReplicas). The event read `SuccessfulRescale … cpu resource utilization (percentage of request) above target`. |
| 4. load stops | It was back to 1 replica after 81–100 s (`All metrics below target`). |
| 5. no requests | The event read `FailedGetResourceMetric: failed to get cpu utilization: missing request for cpu in container web …`, and ScalingActive was False. |
