# Lab 11.01: LoadBalancer Services

Service type LoadBalancer on a three-node kind cluster, with MetalLB v0.16.2 in L2 mode playing the cloud. The lab covers:
- what happens with no implementation installed
- how MetalLB assigns an IP, and which node answers ARP for it
- externalTrafficPolicy Cluster vs Local: the source IP, the health check node port, and nodes without endpoints
- deleting the Service

## What it needs

- Linux with Docker, plus `jq`, `curl` and `ip`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `kindest/node:v1.37.0`, `quay.io/metallb/controller:v0.16.2` and `quay.io/metallb/speaker:v0.16.2`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- MetalLB's manifest is included as `k8s/metallb-native-v0.16.2.yaml`, the unmodified file from github.com/metallb/metallb `config/manifests/metallb-native.yaml` at tag v0.16.2.
- No host ports are published. LoadBalancer IPs come from a pool of 11 addresses (`.255.200`–`.255.210`) on the kind Docker network, which only this machine can reach.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 27 checks against results.txt
./cleanup.sh   # deletes the cluster (MetalLB with it) and work/
```

## Files in k8s/

- `kind.yaml`: 1 control plane + 2 workers
- `app.yaml`: nginx `web` pinned to `lb1-worker`, answering `pod=<name> client=<address it sees>`, plus a LoadBalancer Service
- `metallb-native-v0.16.2.yaml`: MetalLB. The IPAddressPool `lb1-pool` and L2Advertisement `lb1-l2` are generated in `lab.sh`, because they depend on your kind network's subnet.

## What I measured (3 runs, 27/27 each)

| Step | Result |
|---|---|
| 0. no implementation | EXTERNAL-IP `<pending>`; ClusterIP and NodePort already allocated |
| 1. MetalLB | IP from `lb1-pool` 2–8 s after the pool existed; annotation `metallb.io/ip-allocated-from-pool: lb1-pool`; no ports published on 0.0.0.0 |
| 2. Cluster | the pod saw a node IP; the ServiceL2Status node matched this host's ARP entry; NodePort ok on `lb1-worker2` (no pod); no healthCheckNodePort |
| 3. Local | the pod saw this host's own address (the real client); `/healthz` gave 200 with localEndpoints 1 on `lb1-worker` and 503 with 0 on `lb1-worker2`; NodePort failed on `lb1-worker2`; MetalLB announced from `lb1-worker`; 10/10 requests ok; switching back released the health check port |
| 4. delete | the IP stopped answering and its ServiceL2Status disappeared |
