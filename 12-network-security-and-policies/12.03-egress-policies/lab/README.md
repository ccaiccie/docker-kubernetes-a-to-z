# Lab 12.03: Egress Policies

Egress NetworkPolicy on a two-node kind cluster, whose default plugin (kindnet) enforces policies. The pod being restricted is `app/client`. The lab covers:
- default deny egress, and what it breaks
- allowing DNS first
- one dependency by pod label
- one external host by `ipBlock`
- "anything except the cluster"
- the API server behind its Service
- allow-all egress

Two helper containers, `np3-ext-a` and `np3-ext-b` (nginx, labelled `techtohire.lab=12.03`), run on the kind Docker network to play "the internet". They publish no ports.

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 3 minutes
./verify.sh    # 19 checks against results.txt
./cleanup.sh   # deletes the cluster, the helper containers and work/
```

## Files in k8s/

- `app.yaml`: namespace `app` (pod `client`, Deployment + Service `api`) and namespace `other` (Deployment + Service `web`, pod `visitor`)
- `default-deny-egress.yaml`: the docs' default deny all egress
- `allow-dns.yaml`: egress to `k8s-app=kube-dns` pods in `kube-system`, UDP and TCP 53
- `client-to-api.yaml`: the client may reach `app=api` pods on TCP 80
- the ipBlock, API server and allow-all policies are generated in `lab.sh` (they need addresses from the running cluster)

## What I measured (3 runs, 19/19 each)

The client's matrix is: DNS lookup of `api`, then wget of `api` and `web.other` by name, and of ext-a and ext-b by IP. From step 3 on, `default-deny-egress`, `allow-dns` and `client-to-api` stay in place; the other policies are removed between steps.

| Step | Result |
|---|---|
| 0. no policy | Everything ok. The API server (`kubernetes.default.svc:443`) was open. The `kubernetes` Service port 443 points at endpoint port 6443. |
| 1. default deny egress | DNS failed, so names gave `bad address`. IPs (ext hosts, the api pod) timed out, and the API server was closed. `other/visitor` → `api` still ok. |
| 2. allow DNS | DNS ok, so names resolved, then the connections timed out. |
| 3. client → api | api ok by name and pod IP. `other` and the external hosts were blocked. |
| 4. ipBlock ext-a/32 | ext-a ok, ext-b blocked. |
| 5. 0.0.0.0/0 except 10.244.0.0/16 | ext-a and ext-b ok. `web.other` blocked by name (Service IP) and by pod IP. |
| 6. API server | ipBlock of the control plane node /32: port 443 closed, port 6443 open (the client connects to :443 both times). |
| 7. allow all egress | Everything ok again. |
