# Lab 16.02: Pod Security

Pod security on a one-node kind cluster. The first part measures securityContext settings from inside the containers:
- user and groups
- `runAsNonRoot`
- a read-only root filesystem
- capabilities, `no_new_privs` and seccomp
- what changes with `privileged: true`

The second part covers Pod Security Admission:
- baseline and restricted namespaces
- warn mode
- a dry-run label change
- a Deployment whose pods are refused

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published. The privileged pod only lists `/dev`. It never mounts or changes anything.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 2 minutes
./verify.sh    # 40 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `security-context.yaml`: six pods:
  - `plain`: no securityContext
  - `as-user`: runAsUser 1000, runAsGroup 3000, fsGroup 2000
  - `nonroot-only`: runAsNonRoot only
  - `readonly`: read-only root, with an emptyDir at /tmp
  - `hardened`: drop ALL, allowPrivilegeEscalation false, RuntimeDefault seccomp
  - `privileged`
- `psa-privileged.yaml`, `psa-hostpath.yaml`, `psa-plain.yaml`: test pods for the admission namespaces
- `psa-restricted-ok.yaml`: a pod that meets restricted
- `psa-deploy.yaml`: Deployment `legacy`, whose pod template does not meet restricted

## What I measured (3 runs, 40/40 each)

| Step | Result |
|---|---|
| 1. defaults | uid 0, CapEff `00000000a80425fb` (14 capabilities), NoNewPrivs 0, Seccomp 0, writable root |
| 2. users | `uid=1000 gid=3000 groups=2000,3000`. A new file was owned by 1000:2000 and the volume by group 2000. The runAsNonRoot pod got CreateContainerConfigError: `container has runAsNonRoot and image will run as root`. |
| 3. read-only | Writing to `/` gave `Read-only file system`, while the `/tmp` emptyDir was writable. |
| 4. hardened | CapEff 0, NoNewPrivs 1, Seccomp 2. `chown` failed with `Operation not permitted`, which the plain pod was allowed to do. |
| 5. privileged | CapEff `000001ffffffffff`, more `/dev` entries, and the machine's disk devices were visible. |
| 6. baseline | The privileged pod was rejected (`violates PodSecurity "baseline:latest": privileged …`), and so was the hostPath pod. An ordinary root pod was accepted. |
| 7. restricted | The ordinary pod was rejected with 4 violations. A compliant pod was accepted and ran as uid 1000. The non-compliant Deployment was created with 0 pods, and its ReplicaSet reported `violates PodSecurity "restricted:latest"`. |
| 8. warn / dry run | With warn=restricted, the pod produced a warning and was still created. A dry-run label change listed `root-pod`, and the label stayed `baseline`. The default namespace has 0 Pod Security labels. |
