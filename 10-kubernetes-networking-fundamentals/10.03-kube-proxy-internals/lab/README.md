# Lab 10.03: kube-proxy Internals

The same Service, read at the kernel level in two kube-proxy modes. The lab builds the kind cluster `kp` with kube-proxy in **iptables** mode, records the rules, deletes it, and rebuilds it in **nftables** mode: the path from cluster IP to pod, random backend selection, how rules grow with endpoints, the reject rule for a Service without endpoints, ClientIP session affinity, and localhost NodePorts.

## What it needs

- Linux with Docker (kernel 5.13 or later for nftables mode), plus `jq` and `python3`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them).
- No ports are published. The lab writes its own kubeconfig to `work/kubeconfig`, and reads rules inside the node containers with `docker exec`.

## Run it

```bash
./lab.sh       # about 5.5 minutes (two clusters, one after the other)
./verify.sh    # 40 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

`work/` keeps the raw rules after a run: `ipt-nat-3.txt` (iptables nat table), `nft-table-3.txt` and `nft-table-affinity.txt` (the `ip kube-proxy` nftables table, without and with affinity).

## Files in k8s/

- `kind-iptables.yaml`, `kind-nftables.yaml`: identical clusters except `networking.kubeProxyMode`
- `web.yaml`: Deployment `web` (3 nginx pods on 8080), Service `web` (80 → http), NodePort Service `web-np` (30081), pod `client`

## What I measured (3 runs, 40/40 each)

| | iptables mode | nftables mode |
|---|---|---|
| path | KUBE-SERVICES → KUBE-SVC-… → 3 × KUBE-SEP-… → DNAT podIP:8080 | `service-ips` map → one chain per Service port → `dnat … numgen random mod 3 map {…}` |
| random choice | probabilities 0.333…, 0.5, rest; 0.05 first at 20 endpoints | `numgen random mod 3`, `mod 20` at 20 endpoints |
| rules for the Service | 11 at 3 endpoints, 62 at 20 (3 per extra endpoint) | 1 rule at 3 and at 20, no per-endpoint chains |
| client IP | preserved | preserved |
| no endpoints | filter-table REJECT "has no endpoints" → connection refused | `no-endpoint-services` → `reject-chain` → connection refused |
| ClientIP affinity | 60 requests → 1 pod; `recent --rcheck --seconds 10800` | 60 requests → 1 pod; one `affinity-…` set per endpoint |
| NodePort 30081 from the node | node IP and 127.0.0.1 | node IP only |

## Experiment

- Scale `web` to 50 and count rules in each mode.
- Set `sessionAffinityConfig.clientIP.timeoutSeconds: 10`, then pause between requests.
- Delete one pod and watch its DNAT target disappear.
