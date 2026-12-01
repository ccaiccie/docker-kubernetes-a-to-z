# Lab 11.02: Cloud Load Balancers, Locally

We can't create cloud load balancers locally, so this lab measures the Kubernetes side, which works the same everywhere. It runs on a two-node kind cluster, with MetalLB v0.16.2 as the implementation. The lab covers:
- real AWS, Azure and GKE annotations on a cluster that doesn't understand them
- `loadBalancerClass`
- the cleanup finalizer
- `allocateLoadBalancerNodePorts: false`
- `ipMode`
- asking for a specific IP
- `loadBalancerSourceRanges`

## What it needs

- Linux with Docker, plus `jq` and `curl`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/). I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `kindest/node:v1.37.0`, `quay.io/metallb/controller:v0.16.2` and `quay.io/metallb/speaker:v0.16.2`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- MetalLB's manifest is included as `k8s/metallb-native-v0.16.2.yaml`, unmodified from tag v0.16.2.
- No host ports are published. IPs come from `.255.220`–`.255.230` on the kind Docker network.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 25 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## What I measured (3 runs, 25/25 each)

| Step | Result |
|---|---|
| 1. cloud annotations | `web-aws` (external, internet-facing, ip targets), `web-azure-internal` and `web-gke-internal` all got pool IPs and answered; annotations stored unchanged |
| 2. loadBalancerClass | `example.com/internal-vip`: `<pending>`, NodePort allocated. Changing it: `may not change once set`. On a ClusterIP Service: ``may only be used when `type` is 'LoadBalancer'``. Unprefixed `internal-vip`: accepted |
| 3. fields | no finalizers; `allocateLoadBalancerNodePorts: false` → no NodePort, IP ok; `ipMode: VIP` |
| 4. specific IP | `metallb.io/loadBalancerIPs` → exactly `.255.229`, answering; deprecated `spec.loadBalancerIP: .255.228` still honored, no warning |
| 5. source ranges | none → ok; `10.0.0.0/8` → timed out; this host's /32 → ok; the NodePort answered throughout |
