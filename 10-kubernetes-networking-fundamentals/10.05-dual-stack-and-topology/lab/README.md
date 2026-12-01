# Lab 10.05: Dual-Stack and Topology

A dual-stack (IPv4 + IPv6) kind cluster whose two workers are labelled as two zones: addresses for nodes, pods and Services, `ipFamilyPolicy` and `ipFamilies`, per-family EndpointSlices and kube-proxy rules, IPv6 traffic and AAAA records, `internalTrafficPolicy: Local`, and `trafficDistribution` (`PreferSameZone`, `PreferSameNode`).

## What it needs

- Linux with Docker that can create IPv6 networks (kind's default `kind` network includes an IPv6 range), plus `jq` and `python3`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them).
- No ports are published. The lab writes its own kubeconfig to `work/kubeconfig`.

## Run it

```bash
./lab.sh       # about 3 minutes
./verify.sh    # 44 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `kind.yaml`: `ipFamily: dual`; workers labelled `topology.kubernetes.io/zone: zone-a` / `zone-b`
- `apps.yaml`: Deployment `web` (4 nginx pods, spread 2 per zone), Deployment `solo` (1 pod, zone-a), `client-a` (zone-a), `client-b` (zone-b)
- `families.yaml`: `web-default` (nothing set), `web-dual` (PreferDualStack), `web-dual-v6first` (PreferDualStack, [IPv6, IPv4]), `web-v6only` (SingleStack, [IPv6])
- `locality.yaml`: `solo-local` (internalTrafficPolicy Local), `solo-cluster`, `web-zone` (PreferSameZone), `web-node` (PreferSameNode), `solo-zone` (PreferSameZone)

## What I measured (3 runs, 44/44 each)

| Step | Result |
|---|---|
| 1. addresses | nodes, podCIDRs and pods: IPv4 + IPv6; Services 10.96.0.0/16 + fd00:10:96::/112; pods 10.244.0.0/16 + fd00:10:244::/56; a /64 per node; `podIP` = the IPv4 one |
| 2. Services | web-default SingleStack IPv4; web-dual two cluster IPs (IPv4 first); web-dual-v6first clusterIP IPv6; web-v6only IPv6 only; changing the primary family is invalid, removing the secondary is allowed; web-dual has an IPv4 and an IPv6 EndpointSlice and 14 rules in iptables + 14 in ip6tables |
| 3. IPv6 | HTTP over both cluster IPs and pod-to-pod over IPv6 (client's IPv6 logged); AAAA only for Services with an IPv6 cluster IP |
| 4. internalTrafficPolicy | solo-local answered on solo's node and timed out on the other node, where kube-proxy has a `DROP` rule "has no local endpoints"; solo-cluster answered from both |
| 5. trafficDistribution | hints = each endpoint's own zone/node; web-default from zone-a reached 4 pods in both zones; web-zone kept each zone's traffic in that zone; web-node stayed on the node; solo-zone fell back cluster-wide for zone-b |

## Experiment

- Scale `web` to 2 and look at the hints.
- Try `ipFamilyPolicy: RequireDualStack`.
- `kubectl drain ds-worker2 --ignore-daemonsets --delete-emptydir-data`, then request `web-zone` from `client-a`.
