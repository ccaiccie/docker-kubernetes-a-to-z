# Lab 16.01: RBAC and Service Accounts

Authentication and authorization on a one-node kind cluster. The lab covers:
- who the kind admin really is
- a new user, `jane`, whose client certificate is issued through the CertificateSigningRequest API
- Roles and RoleBindings
- a group bound to the built-in `edit` ClusterRole
- a ClusterRoleBinding for nodes
- RBAC's escalation check
- a ServiceAccount token, decoded and then used from inside a pod

## What it needs

- Linux with Docker, plus `jq` and `openssl`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published.
- The lab uses its own kubeconfigs in `work/` (the admin's and jane's) and never touches `~/.kube/config`. Jane's private key stays in `work/`, and cleanup deletes it.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 2 minutes
./verify.sh    # 37 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `namespace.yaml`: `dev`
- `pod-reader.yaml`: Role `pod-reader` (get/list/watch pods) and RoleBinding `jane-reads-pods`
- `team-edit.yaml`: RoleBinding of ClusterRole `edit` to group `dev-team`, in `dev`
- `node-viewer.yaml`: ClusterRole `node-viewer` and ClusterRoleBinding for jane
- `binder.yaml`: lets jane create RoleBindings in `dev`
- `escalate.yaml`: jane binding ClusterRole `admin` to herself, which is refused
- `sa-pods.yaml`: ServiceAccount `app`, pod `app` that uses it, and pod `no-token` (`automountServiceAccountToken: false`)
- `sa-binding.yaml`: RoleBinding of `pod-reader` to ServiceAccount `app`

## What I measured (3 runs, 37/37 each)

| Step | Result |
|---|---|
| 1. admin | `kubernetes-admin`, groups `kubeadm:cluster-admins,system:authenticated`. Certificate subject `CN=kubernetes-admin,O=kubeadm:cluster-admins`, issuer `CN=kubernetes`. |
| 2. jane | The CSR stayed Pending until approved, then was Approved. The certificate is `CN=jane,O=dev-team`, valid for 1 day. `whoami` returns jane with groups dev-team and system:authenticated. |
| 3. no RBAC | `User "jane" cannot list resource "pods" in API group "" in the namespace "dev"` |
| 4. Role | jane could list pods in dev. She could not list them in default, delete them, or get secrets. |
| 5. group edit | jane could create a Deployment in dev but not in default. She could get secrets, and could not create roles or rolebindings. |
| 6. cluster scope | Nodes were Forbidden at the cluster scope. After the ClusterRoleBinding she could see 1 node. |
| 7. escalation | Binding pod-reader to bob was allowed. Binding admin to herself was refused: `attempting to grant RBAC permissions not currently held`. |
| 8. ServiceAccount | The pod had `ca.crt,namespace,token`, and the no-token pod had 0 files. The token had sub `system:serviceaccount:dev:app`, aud `https://kubernetes.default.svc.cluster.local`, exp 1 year, warnafter 3607 s, and was bound to the pod. There were 0 Secrets in dev. An API call from the pod got 403, then a PodList once the binding existed. The ServiceAccount could not delete pods. |
