# Lab 08.02: Cluster architecture

Opens up a two-node kind cluster and looks at every component: the node containers, the static pods, the kubelet, the API server, etcd, the scheduler, the controller manager, kube-proxy and the container runtime. Then it stops the scheduler, the controller manager and a node's kubelet, one at a time, to show what each one is responsible for.

## What it needs

- Linux with Docker, plus `jq` and `bc`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `nginx:alpine` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them).
- No ports are published. The lab writes its own kubeconfig to `work/kubeconfig`.

## Run it

```bash
./lab.sh       # about 3 minutes
./verify.sh    # 38 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

The lab stops components by moving their static pod manifest out of `/etc/kubernetes/manifests` inside the control-plane node container, and moves it back afterwards. It stops the worker's kubelet with `systemctl` inside the worker node container, and starts it again. Nothing on your host is changed.

## What I measured (3 runs, 38/38 each)

| Step | Result |
|---|---|
| 1. nodes | two Docker containers: arch-control-plane, arch-worker. The control plane runs etcd, kube-apiserver, kube-controller-manager, kube-scheduler, kube-proxy, kindnet, CoreDNS and the local-path provisioner. The worker runs kube-proxy and kindnet. Runtime: containerd v2.3.4 |
| 2. kubelet | a systemd service on both nodes, not a container. Static pod manifests: etcd, kube-apiserver, kube-controller-manager, kube-scheduler |
| 3. API server | v1.37.0, /readyz ok. `kubectl get pods -v=6` shows `GET https://127.0.0.1:<port>/api/v1/namespaces/default/pods?limit=500` with status 200 OK |
| 4. etcd | 1 key for the Deployment, 1 per pod, 413–418 keys in total; values start with the protobuf prefix `k8s` |
| 5. scheduler | stopped: 2 new pods stay Pending with no node. Restarted: scheduled in 2.6–3.2 s |
| 6. controller manager | stopped: a deleted pod is not replaced (1 of 2 after 10 s). Restarted: replaced after 21–23 s (leader election lease, default 15 s) |
| 7. kube-proxy | mode iptables; 8 rules on the worker mention default/arch-web; the ClusterIP answers 200 |
| 8. kubelet stopped | the node's Ready condition becomes Unknown after ~47–48 s, but both web containers keep running and still answer 200; restarted, the node is Ready again |

## Experiment

- Stop etcd's manifest and run `kubectl get pods` (then put it back).
- Run `kubectl get --raw /metrics | head` and `kubectl get lease -n kube-system`.
- Look at the static pod manifests: `docker exec arch-control-plane cat /etc/kubernetes/manifests/kube-scheduler.yaml`.
