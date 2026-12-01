# Lab 18.04: Troubleshooting Networking

The docs' "Debug Services" checklist, applied to a working nginx Service that the lab breaks six ways, one at a time:
1. a wrong selector
2. a wrong targetPort
3. pods that aren't ready
4. a DNS name used from the wrong namespace
5. a DNS outage
6. a NetworkPolicy that drops traffic

Then a check of kube-proxy. Every test runs from client pods inside the cluster.

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 28 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `app.yaml`: Deployment `web` (2 replicas, readiness probe), a `client` pod, namespace `other`, and a second `client` there
- `svc-bad-selector.yaml`, `svc-bad-port.yaml`, `svc-good.yaml`: three versions of Service `web`
- `deny-ingress.yaml`: a default-deny ingress policy in `default`
- `allow-client.yaml`: lets `app=client` reach `app=web` on port 80

## What I measured (3 runs, 28/28 each)

| Bug | From the client | Found by |
|---|---|---|
| selector `wbe` | connection refused | 0 endpoints; selector `wbe` vs label `web`, while DNS still resolves |
| targetPort 8080 | connection refused | 2 ready endpoints on port 8080, while the pod IP on port 80 answers |
| both pods unready | connection refused | 0 of 2 endpoints ready, though both pods are Running |
| short name from `other` | bad address | the search list starts with `other.svc.cluster.local`; `web.default` and the FQDN both work |
| CoreDNS scaled to 0 | bad address by name | the ClusterIP still works |
| default-deny ingress | timed out | the policy is listed. An allow rule fixes the `default` client; `other` still times out. |
| kube-proxy | — | 2 pods in iptables mode, with rules for `default/web` on the worker |
