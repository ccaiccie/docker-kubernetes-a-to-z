# Lab 12.04: Network Policy Patterns and Testing

Rolling out and testing NetworkPolicies on a two-node kind cluster, whose default plugin (kindnet) enforces them, in namespace `shop`. The lab covers:
- rollout order, deny first vs allow first, measured with a request every half second
- a typo'd selector that silently protects nothing, and a lint that catches it
- what happens to an already-open TCP connection when its pod is isolated
- connectivity tests as code

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh             # about 3 minutes
./verify.sh          # 18 checks against results.txt
./lint-policies.sh   # pods each policy selects, and pods no policy selects (namespace shop)
./test-policies.sh   # runs k8s/expected.txt
./cleanup.sh         # deletes the cluster and work/
```

## Files

- `k8s/app.yaml`: Deployment + Service `web` (2 replicas), pods `frontend`, `intruder` and `listener`, and pod `streamer` (sends a line a second on TCP 9000, plus nginx on 80 for new-connection tests)
- `k8s/web-default-deny.yaml`, `k8s/web-allow-frontend.yaml`: the policy pair being rolled out
- `k8s/web-typo.yaml`: `app: wbe` instead of `app: web`
- `k8s/streamer-deny.yaml`: isolates the streamer for ingress
- `k8s/expected.txt`: one test per line (from-pod host port open|closed)
- `lint-policies.sh`, `test-policies.sh`: the two tools (the lint handles matchLabels only)

## What I measured (3 runs, 18/18 each)

| Step | Result |
|---|---|
| 0. no policy | frontend and intruder reach web |
| 1. deny first (allow 4 s later) | 3 of 24 requests failed in every run, then ok |
| 2. allow first (deny 4 s later) | 0 of 24 failed; intruder blocked at the end |
| 3. typo | accepted; intruder still reaches web; lint: `selects 0 pod(s)`, every pod unselected |
| 4. open connection | the established stream kept flowing after isolation; new connections were blocked |
| 5. tests as code | 3/3 as expected; after deleting the allow rule, 2/3 with `FAIL frontend -> web:80 expected open, got closed`; default deny selects 6 pods |
