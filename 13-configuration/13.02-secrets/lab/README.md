# Lab 13.02: Secrets

What Kubernetes Secrets protect and what they don't, on a one-node kind cluster: types and validation, base64 vs encryption, the bytes in etcd, encryption at rest switched on live, Secrets in pods, and the two RBAC traps (create pods, list secrets).

Every credential here is a dummy value. The encryption key is generated at random inside the kind node and deleted with the cluster.

## What it needs

- Linux with Docker, plus `jq` and `openssl`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `alpine:latest` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them).
- No ports are published. The lab writes its own kubeconfig to `work/kubeconfig`. Run one kind lab at a time.
- Step 4 edits the kube-apiserver static pod manifest **inside the kind node** (never on your machine).

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 37 checks against results.txt
./cleanup.sh   # deletes the cluster (and the key) and work/
```

## Files in k8s/

- `secrets.yaml`: `db-creds` (Opaque, stringData) and `basic` (basic-auth)
- `bad-tls.yaml`: a TLS Secret without `tls.key` (rejected)
- `consumer.yaml`: pod with two containers; only `sh` gets the Secret (env + tmpfs volume, mode 0400)
- `rbac.yaml`: ServiceAccounts `dev` (pods + pods/log, nothing on secrets) and `lister` (list secrets only)
- `sneaky.yaml`: the pod `dev` creates to read a Secret it can't get

## What I measured (3 runs, 37/37 each)

| Step | Result |
|---|---|
| 1. types | Opaque, basic-auth, tls (tls.crt, tls.key), dockerconfigjson (.dockerconfigjson); TLS without a key → `data[tls.key]: Required value`; stringData stored as base64 data |
| 2. base64 | `bm90LWEt…` decodes to the password; describe shows "24 bytes" only |
| 3. etcd | unencrypted prefix, password readable with grep |
| 4. encryption | API server restarted in 46–58 s; new Secret `k8s:enc:secretbox:v1:key1`, no plaintext; old Secret plaintext until `get … | replace`, then encrypted; the API still returns the value |
| 5. pods | env and file deliver it; tmpfs; mode 400; the other container sees nothing; pod spec and describe hold only a reference |
| 6. RBAC | dev: get secrets no, create pods yes, Forbidden, but reads it via a pod's logs; lister: get no, list yes, list returns every value |

## Experiment

- Put `identity` first and restart: which provider do new Secrets get?
- Add `key2` above `key1`, rewrite all Secrets, check the prefix.
- Give `dev` only `pods/exec` on an existing pod: enough to read a Secret?
