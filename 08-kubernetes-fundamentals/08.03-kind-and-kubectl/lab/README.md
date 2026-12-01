# Lab 08.03: kind and kubectl

Two small kind clusters in one kubeconfig, and a tour of the kubectl commands you'll use every day: contexts, `get` and its output formats, `describe`, `logs`, `exec`, `port-forward`, `run`, `expose`, `explain`, `api-resources`, `auth can-i`, and the move from imperative commands to declarative YAML with `--dry-run`, `diff` and `apply`.

## What it needs

- Linux with Docker, plus `curl`, `jq` and `bc`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them).
- Ports 8190 and 8191 free on 127.0.0.1.

The lab keeps both clusters in its own kubeconfig, `work/kubeconfig`. It never touches `~/.kube/config`.

## Run it

```bash
./lab.sh       # about 2.5 minutes
./verify.sh    # 43 checks against results.txt
./cleanup.sh   # deletes both clusters and work/
```

Both clusters keep running after `lab.sh`:

```bash
export KUBECONFIG=$PWD/work/kubeconfig
kubectl config get-contexts
kubectl get all
```

## What I measured (3 runs, 43/43 each)

| Step | Result |
|---|---|
| 1. kind | clusters kk and kk2 created in ~45–50 s each; each node is a Docker container; `extraPortMappings` published 127.0.0.1:8190; `kind load` put nginx:alpine and alpine:latest into the node |
| 2. contexts | one kubeconfig with contexts kind-kk and kind-kk2, each pointing at its own API server on 127.0.0.1. The last cluster created became the current context. `use-context` switches it, and `--context` targets one command |
| 3. get, describe | `create deployment` made 2 pods; `--show-labels`, `-o wide`; `describe` of one pod shows its events (Scheduled, Pulled, Created, Started), but describing several pods at once shows none |
| 4. output | `-o name`, `-o jsonpath` (2/2), `-o json \| jq`, `-o custom-columns`, `-o yaml` |
| 5. inside pods | `exec` runs in the pod; `logs` shows the request made with exec; `port-forward` to 127.0.0.1:8191 returned 200; `run --rm -i` printed its output and removed the pod |
| 6. NodePort | `expose` + nodePort 30080, reachable on 127.0.0.1:8190 through kind's port mapping: 200 |
| 7. built-in help | `explain deployment.spec.replicas`: "Number of desired pods."; 71 API resource types; deployments = deploy, apps/v1; kind's admin kubeconfig can delete nodes |
| 8. declarative | `--dry-run=client -o yaml` created nothing but wrote YAML; `diff` exited 1 and showed replicas 1 → 3; `--dry-run=server` validated without changing anything; `replicas: three` was rejected by the server; `apply` made it 3; `delete -f` removed it |

## Experiment

- `kubectl get pods -w` in one terminal while you scale in another.
- `kubectl get deploy kk-web -o jsonpath='{.spec.template.spec.containers[*].image}'`
- `kind export logs work/logs --name kk` and browse what the node recorded.
