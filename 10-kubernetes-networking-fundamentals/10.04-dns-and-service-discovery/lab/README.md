# Lab 10.04: DNS and Service Discovery

Cluster DNS on a three-node kind cluster: CoreDNS and the kubelet's settings, a pod's `resolv.conf`, every record type Kubernetes publishes, how the search list and `ndots` multiply queries (counted in CoreDNS's own query log), DNS policies, headless Services and readiness, and what a CoreDNS outage breaks.

## What it needs

- Linux with Docker, plus `jq` and `python3`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them).
- No ports are published. The lab writes its own kubeconfig to `work/kubeconfig`.
- Nothing is sent to your own DNS servers: the ndots tests use a zone (`example.test`) that the lab makes CoreDNS serve itself, the probe pods use the cluster's search list without your node's extra domains, and the lab only resolves names through pods that use kube-dns. The lab records how many extra search domains your node adds, never their names.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 55 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

After `lab.sh`, `work/` holds `Corefile.orig`, `Corefile.lab` (with `log` and the `hosts` block) and `queries-*.txt`: the exact queries CoreDNS logged for each ndots test.

## Files in k8s/

- `kind.yaml`: one control plane, two workers
- `apps.yaml`: Deployment `web` (3 nginx pods, named port `http`, Ready only while `/healthz` exists); Services `web`, `web-h` (headless) and `web-h-all` (headless, `publishNotReadyAddresses`); headless Service `grp` and pod `db1` (`hostname: db-1`, `subdomain: grp`); pod `client` in `default` and in namespace `team`
- `policies.yaml`: pods with `dnsPolicy: Default`, hostNetwork + `ClusterFirst`, hostNetwork + `ClusterFirstWithHostNet`
- `probes.yaml`: `probe5` and `probe1` (`dnsPolicy: None`, cluster search list, `ndots:5` / `ndots:1`)

## What I measured (3 runs, 55/55 each)

| Step | Result |
|---|---|
| 1. CoreDNS | 2 replicas behind `kube-dns` 10.96.0.10; kubelet `clusterDNS` 10.96.0.10, `clusterDomain` cluster.local; Corefile plugins errors, health, ready, kubernetes, prometheus, forward, cache, loop, reload, loadbalance |
| 2. resolv.conf | `nameserver 10.96.0.10`; search `default.svc.cluster.local svc.cluster.local cluster.local` (+ the node's own domains); `ndots:5`; namespace `team` searches `team.svc.cluster.local` first |
| 3. records | A → cluster IP; SRV `_http._tcp.web…` → port 80, `web.default.svc.cluster.local`; headless → 3 pod IPs, 3 SRV answers; dashed pod records; `db-1.grp.default.svc.cluster.local`; PTR → Service name; `web` from `team` fails, `web.default` works |
| 4. ndots | `web` 2 lookups; `web.default` 4; `db.example.test` 8 (3 search names, then as typed); trailing dot 2; `ndots:1` 2; a missing name 8 with no answer |
| 5. policies | Default and hostNetwork+ClusterFirst → node resolver; ClusterFirstWithHostNet → kube-dns; unset → ClusterFirst |
| 6. readiness | one pod unready → `web-h` returns 2, `web-h-all` 3; `web` unchanged |
| 7. outage | CoreDNS at 0: lookups fail after about 10 s; the cluster IP still works; requests by name fail; back at 2 replicas, lookups work |

## Experiment

- `kubectl exec client -- nslookup -type=SRV _http._tcp.web-h.default.svc.cluster.local`
- Look up names with 3 and 4 dots from `probe5` and count lines in CoreDNS's log.
- Give a pod `ndots:2` and look up `web.default`.
