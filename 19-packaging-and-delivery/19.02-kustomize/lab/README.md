# Lab 19.02: Kustomize

Kustomize as built into kubectl (v5.8.1), on a two-node kind cluster: a base and two overlays (dev and prod). The lab covers:
- building without a cluster
- applying, and previewing with `kubectl diff -k`
- a configuration change that rolls pods
- what `kubectl delete -k` leaves behind

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/). I used kind v0.33.0 and kubectl v1.37.3. No separate Kustomize install is needed.
- Images: `nginx:alpine` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published. Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 3 minutes (edits a copy of k8s/ in work/, never the originals)
./verify.sh    # 23 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `base/`: Deployment `web`, Service `web`, and `configMapGenerator` `web-settings` (GREETING, LOG_LEVEL)
- `overlays/dev/`: namespace dev, prefix `dev-`, env=dev (with selectors), image nginx:alpine, LOG_LEVEL=debug (merge)
- `overlays/prod/`: namespace prod, prefix `prod-`, env=prod (with selectors), image nginx:alpine, 3 replicas, `resources-patch.yaml`

## What I measured (3 runs, 23/23 each)

| Step | Result |
|---|---|
| 1. build | prod: `prod-web` ×2 and `prod-web-settings-<hash>`, namespace prod, the Deployment references the hashed name, nginx:alpine, 3 replicas, `env: prod` in the selector, a 64Mi limit; dev: LOG_LEVEL=debug, GREETING=hello, 1 replica, a different hash |
| 2. apply | dev 1 ready, prod 3 ready, env `hello info`; `diff -k` exit 0 |
| 3. change | GREETING=hi in the base: `diff -k` exit 1, new ConfigMap name in 2 places; apply → revision 1 → 2, pods show `hi`; 2 ConfigMaps in prod |
| 4. delete | `delete -k overlays/dev` failed with `configmaps "dev-web-settings-<new hash>" not found`; with `--ignore-not-found` the old-hash ConfigMap was left |
