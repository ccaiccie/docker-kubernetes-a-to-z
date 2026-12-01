# Lab 12.06: Egress Gateways and NAT

What a server outside the cluster sees when pods call it, and an egress gateway built from parts: a proxy pinned to one node, plus egress NetworkPolicies. It runs on a three-node kind cluster, with kindnet enforcing policies. The lab covers:
- the source address a partner sees for pods on different nodes
- one proxy, one address
- making the proxy the only way out
- what happens when the proxy moves

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/). I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- One helper container, `egw1-ext` (nginx, label `techtohire.lab=12.06`), plays the partner on the kind Docker network. No ports are published.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 13 checks against results.txt
./cleanup.sh   # deletes the cluster, the helper container and work/
```

## What I measured (3 runs, 13/13 each)

| Step | Result |
|---|---|
| 0. partner | outside the pod range, reachable from this host |
| 1. direct | client-1 seen as egw1-worker, client-2 as egw1-worker2; never a pod IP; a masquerade rule exists on the node |
| 2. via proxy | both clients seen as egw1-worker (the proxy's node) |
| 3. locked | apps may reach only DNS and the proxy; the proxy may reach only DNS and the partner /32: direct blocked, via proxy ok, other destinations blocked |
| 4. moved | proxy on egw1-worker2: client-1 seen as egw1-worker2 |
