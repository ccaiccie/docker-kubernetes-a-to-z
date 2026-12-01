# Lab 13.01: ConfigMaps

ConfigMaps on a one-node kind cluster: four ways to create them, environment variables, the command line and files, missing and optional keys, how updates reach running pods (or don't), rolling out a config change, immutable ConfigMaps, the 1 MiB limit, the same-namespace rule, one manifest in two environments, and binaryData.

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH (I used kind v0.33.0 and kubectl v1.37.3).
- Images: `nginx:alpine`, `alpine:latest` and `kindest/node:v1.37.0` (pulled if missing, removed by cleanup only if the lab pulled them).
- No ports are published. The lab writes its own kubeconfig to `work/kubeconfig`. Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 4 minutes (it waits for the kubelet to sync updated files)
./verify.sh    # 46 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files

- `files/app.env`, `files/default.conf`: inputs for `--from-env-file` and `--from-file`
- `k8s/app-config.yaml`: the ConfigMap `app-config` (APP_COLOR, APP_MODE, settings.ini)
- `k8s/pods.yaml`: `env-pod` (envFrom + valueFrom), `vol-pod` (volume, items, subPath), `missing-key`, `optional-key`
- `k8s/cmd.yaml`: `$(VAR)` substitution in a container's command
- `k8s/web.yaml`: nginx with its server block from the ConfigMap `web-conf`
- `k8s/immutable.yaml`, `k8s/other-ns.yaml`, `k8s/envs.yaml`

## What I measured (3 runs, 46/46 each)

| Step | Result |
|---|---|
| 1. create | literals, file (key = file name, or renamed), env file (comments skipped), YAML; values are strings; no `spec` |
| 2. env | envFrom and valueFrom work; the key `settings.ini` was exported too; a missing key → `CreateContainerConfigError`; `optional: true` → runs with the variable unset; `$(VAR)` expanded in the command, unknown names left as written |
| 3. files | one read-only file per key, symlinked through `..data`; `items` and `subPath` |
| 4. update | files updated after 64 s (`..data` swapped to a new directory); items too; subPath never; env vars only in a new pod |
| 5. rollout | nginx kept serving v1 after its file changed; `rollout restart` → v2 |
| 6. immutable | data and the flag can't change; delete and recreate |
| 7. limits | 1,100,000 bytes rejected ("may not be more than 1048576 bytes"); a ConfigMap in another namespace: "not found" |
| 8. envs, binary | the same manifest in `dev` and `prod` printed different settings; a gzip file went to `binaryData` and came back byte-identical |

## Experiment

- `kubectl edit cm app-config` and watch `/config/APP_COLOR` in `vol-pod`.
- Add a pod-template annotation with a hash of `web-conf` so a config change triggers a rollout.
