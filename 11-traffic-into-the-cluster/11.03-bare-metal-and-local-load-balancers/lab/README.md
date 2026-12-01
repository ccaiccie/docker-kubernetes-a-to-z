# Lab 11.03: MetalLB in Depth

MetalLB v0.16.2 in L2 mode on a three-node kind cluster. The lab covers:
- pools with and without autoAssign, and choosing a pool by annotation
- running out of addresses
- two Services sharing one IP
- the control-plane exclusion label
- failover when the announcing node freezes (`docker pause`)

## What it needs

- Linux with Docker, plus `jq` and `curl`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/). I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `kindest/node:v1.37.0`, `quay.io/metallb/controller:v0.16.2` and `quay.io/metallb/speaker:v0.16.2`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- MetalLB's manifest is included unmodified as `k8s/metallb-native-v0.16.2.yaml`.
- No host ports are published. IPs come from `.255.240`–`.255.245` on the kind Docker network.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 5 minutes
./verify.sh    # 17 checks against results.txt
./cleanup.sh   # unpauses any paused node, deletes the cluster and work/
```

## What I measured (3 runs, 17/17 each)

| Step | Result |
|---|---|
| 1. pools | no annotation → `lb3-default`; `metallb.io/address-pool: lb3-reserved` → an address from `.255.244`–`.255.245` |
| 2. exhaustion | 4 Services used the 4 default addresses; the 5th was `<pending>` with event `Failed to allocate IP … no available IPs`; the reserved pool wasn't used; deleting one gave the 5th an address |
| 3. sharing | two Services with key `demo` and `.255.243`: same IP, port 80 and 8080 both answered |
| 4. control plane | `node.kubernetes.io/exclude-from-external-load-balancers` present; a worker announced |
| 5. failover | freezing the announcing worker: the IP answered again in about 2 s, announced by the other worker; still ok after unpause |
