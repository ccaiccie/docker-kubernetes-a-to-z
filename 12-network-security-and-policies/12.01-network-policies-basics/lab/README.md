# Lab 12.01: Network Policy Basics

NetworkPolicy on a two-node kind cluster, whose default plugin (kindnet) enforces policies. The lab covers:
- the default (everything allowed)
- isolating a pod for ingress
- an allow rule by label and port
- policies that add up
- the node's own traffic and egress staying open
- policies that follow labels

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 3 minutes
./verify.sh    # 23 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `app.yaml`: servers `web` (Deployment + Service) and `api` (pod + Service), plus clients `client` and `intruder`
- `web-isolate.yaml`: selects `app=web` for Ingress, with no rules
- `web-allow-client.yaml`: allows `app=client` on TCP 80
- `web-allow-intruder.yaml`: a separate allow rule for `app=intruder`

## What I measured (3 runs, 23/23 each)

| Step | Result |
|---|---|
| 1. default | 0 policies. client→web, intruder→web and intruder→api all worked. The enforcer is the `kindnet` DaemonSet. |
| 2. isolate | client→web and intruder→web were blocked (timed out), while intruder→api stayed ok. web stayed Ready with 0 restarts (node probes are allowed), and web→api was ok (egress is not isolated). |
| 3. allow client | client worked via the Service and via the pod IP, and intruder was blocked both ways. |
| 4. additive | With 3 policies, the intruder and the client were both ok. Deleting the intruder rule blocked the intruder again. |
| 5. labels | Relabelling the intruder `app=client` allowed it within 0–1 s, and relabelling it back blocked it again. |
| 6. delete all | open again |
