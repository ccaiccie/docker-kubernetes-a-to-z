# Lab 12.05: Cluster Network Policies

ClusterNetworkPolicy (network-policy-api v0.3.1, standard channel, v1beta1) on a two-node kind cluster. The lab covers:
- installing the official CRD
- what the API accepts and rejects
- what happens when the network plugin (kindnet) doesn't implement it
- the namespaced NetworkPolicy workaround
- who can change which kind of policy

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/). I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- `k8s/clusternetworkpolicy-crd-v0.3.1-standard.yaml` is the unmodified CRD from github.com/kubernetes-sigs/network-policy-api, tag v0.3.1, `config/crd/standard/`.
- No ports are published. Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 3 minutes
./verify.sh    # 21 checks against results.txt
./cleanup.sh   # deletes the cluster (and the CRD with it) and work/
```

## Files in k8s/

- `app.yaml`: tenants a (web), b and c (clients)
- `cnp-deny-b-to-a.yaml`: Admin tier, priority 10, Deny from tenant-b to tenant-a
- `cnp-baseline.yaml`: Baseline tier default deny from all namespaces
- `cnp-pass.yaml`: Admin tier Pass for a monitoring namespace
- `np-not-tenant-b.yaml`: the namespaced workaround (NotIn)

## What I measured (3 runs, 21/21 each)

| Step | Result |
|---|---|
| 1. install | 0 → `clusternetworkpolicies`, cluster-scoped, versions v1alpha2 + v1beta1 (stored), bundle v0.3.1 standard |
| 2. validation | priority 1001: `should be less than or equal to 1000`; tier Developer and action Allow: `Unsupported value`; Accept: accepted |
| 3. unenforced | Admin Deny created (tier Admin, priority 10), traffic unchanged; kindnet can list networkpolicies but not clusternetworkpolicies; Baseline and Pass also accepted, traffic unchanged |
| 4. workaround | NotIn NetworkPolicy: tenant-b blocked, tenant-c ok |
| 5. RBAC | alice (admin in tenant-a) can delete NetworkPolicies but can't create or delete ClusterNetworkPolicies; after she deleted the workaround, tenant-b reached tenant-a again |
