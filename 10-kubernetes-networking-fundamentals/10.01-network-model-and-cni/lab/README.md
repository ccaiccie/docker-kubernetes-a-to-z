# Lab 10.01: The Network Model and CNI

The Kubernetes network model tested on a three-node kind cluster: address ranges and per-node pod CIDRs, pod-to-pod traffic without NAT (same node and across nodes), one network namespace per pod, hostNetwork, what kind's CNI plugin (kindnet) set up on a node, a CNI plugin run by hand, and source NAT when traffic leaves the cluster.

## What it needs

- Linux with Docker, plus `jq` and `python3`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them).
- No ports are published. The lab writes its own kubeconfig to `work/kubeconfig`. It runs commands inside the kind node containers with `docker exec`, and step 5 creates and deletes a network namespace inside one of them.

## Run it

```bash
./lab.sh       # about 5 minutes
./verify.sh    # 38 checks against results.txt
./cleanup.sh   # deletes the cluster, the net-outside container and work/
```

## Files in k8s/

- `kind.yaml`: one control plane, two workers
- `pods.yaml`: `server` (nginx) and `client-same` on worker 1, `client-other` on worker 2, `duo` (nginx + alpine), `clash` (two nginx), `hostnet` (hostNetwork)
- `cni-demo.json`: the config piped to the `ptp` plugin in step 5 (range 10.123.0.0/24)

## What I measured (3 runs, 38/38 each)

| Step | Result |
|---|---|
| 1. ranges | Services 10.96.0.0/16; pods 10.244.0.0/16, a /24 per node; node IPs from Docker's `kind` network; all 8 pod-network pods inside their node's podCIDR; hostNetwork pod = node IP; kube-proxy uses hostNetwork |
| 2. pod to pod | nginx logged the client pod's own IP from the same node and from the other node (no NAT); a node's own curl showed the node IP; ping TTL 63 same node, 62 across nodes |
| 3. namespaces | duo's containers share one IP and reach each other on localhost; clash's second nginx: `bind() to 0.0.0.0:80 failed (98: Address in use)` |
| 4. kindnet | `/etc/cni/net.d/10-kindnet.conflist`: ptp + portmap, host-local IPAM; pod eth0 is a veth pair; route per local pod via its veth; other nodes' ranges via their node IP; one IPAM file per pod |
| 5. by hand | VERSION lists 1.0.0; ADD gave 10.123.0.2/24 (gateway .1) in a new namespace, an IPAM file holding the container ID and a node route; DEL removed both |
| 6. egress | a container outside the cluster saw the node IP (MASQUERADE); it could not reach the pod IP |

## Experiment

- Run `ip route` in each node (`docker exec net-worker ip route`) and match the routes to the podCIDRs.
- Change `cni-demo.json` to a different subnet and run step 5 by hand.
- Create a cluster with `networking.disableDefaultCNI: true` and check the nodes' Ready condition before and after installing a plugin.
