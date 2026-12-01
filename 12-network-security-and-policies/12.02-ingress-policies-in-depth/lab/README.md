# Lab 12.02: Ingress Policies in Depth

Ingress NetworkPolicy patterns on a two-node kind cluster, whose default plugin (kindnet) enforces policies. The namespaces are `prod`, `dev` and `monitoring`. The lab covers:
- default deny for a whole namespace
- allowing the same namespace
- another namespace, selected by its `kubernetes.io/metadata.name` label, on a named port
- the AND vs OR trap in a `from` list, and how `kubectl describe` shows it
- `ipBlock` with `except`
- port ranges with `endPort`

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 3 minutes
./verify.sh    # 18 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `app.yaml`: the three namespaces (`dev` has the label `env=dev`); Deployment `web` in prod (nginx on 80 `http` and a second nginx on 8080 `metrics`) with its Service; clients `prod/local-client`, `dev/client` (role=client), `dev/tester` (role=tester) and `monitoring/scraper`
- `default-deny.yaml`: the docs' default deny all ingress
- `allow-same-namespace.yaml`: `from: [podSelector: {}]`
- `allow-monitoring.yaml`: from the namespace named `monitoring`, to port `metrics` only
- `dev-and.yaml` / `dev-or.yaml`: the same policy, `dev-testers`, with one `from` element and with two
- the ipBlock and endPort policies are generated in `lab.sh` (they need the tester's IP and the pod CIDR)

## What I measured (3 runs, 18/18 each)

The default deny policy stays in place from step 1 onwards; the other policies are removed between steps.

| Step | Result |
|---|---|
| 0. no policy | All four clients ok; the scraper reached :8080 too. Namespace `monitoring` carries `kubernetes.io/metadata.name=monitoring`. |
| 1. default deny | All four blocked (timed out), including prod's own client. |
| 2. same namespace | Only `prod/local-client` ok. |
| 3. monitoring, named port | scraper→:8080 ok, scraper→:80 blocked, dev client→:8080 blocked. |
| 4. AND vs OR | AND: only the tester ok; describe shows 1 From block. OR: dev client and tester ok (local client and scraper blocked); describe shows 2 From blocks. |
| 5. ipBlock | `10.244.0.0/16` except the tester's /32: everyone except the tester ok. |
| 6. endPort | 80–8080 from monitoring: scraper ok on 80 and 8080, dev client blocked. |
