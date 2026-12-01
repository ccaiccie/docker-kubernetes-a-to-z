# Lab 16.03: Cluster Hardening Basics

Hardening checks on a one-node kind cluster. The lab covers:
- what the API server answers without credentials
- which authorization and admission settings kind starts with
- turning on audit logging with a policy, then reading what it recorded
- two ValidatingAdmissionPolicies: one that denies unpinned image tags, and one that only warns and audits

## What it needs

- Linux with Docker, plus `jq` and `curl`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Image: `kindest/node:v1.37.0`. The lab pulls it if it's missing, and cleanup removes it only if the lab pulled it.
- The API server is reached only on 127.0.0.1. Image checks use server-side dry runs, and the test Deployment has 0 replicas, so nothing is pulled.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 3 minutes (the API server restarts once)
./verify.sh    # 28 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `audit-policy.yaml`:
  - Secrets at Metadata
  - ConfigMaps in `audit-demo` at RequestResponse
  - Deployments in `audit-demo` at Metadata
  - everything else None
- `namespaces.yaml`: `audit-demo` (labelled `policy=enforced`) and `sandbox`
- `policy-pinned-tags.yaml`: a VAP plus a Deny binding for namespaces labelled `policy=enforced`
- `policy-team-label.yaml`: a VAP plus a Warn,Audit binding that applies everywhere

## What I measured (3 runs, 28/28 each)

| Step | Result |
|---|---|
| 1. exposure | The API server listens on 127.0.0.1. Anonymous `/version` returned v1.37.0 and `/readyz` returned ok, while secrets returned 403 for `system:anonymous`. Flags: `Node,RBAC`, NodeRestriction, anonymous-auth at its default, no encryption config. `system:public-info-viewer` is bound to system:authenticated and system:unauthenticated. |
| 2. audit | The API server came back after 42–47 s. The admin's secret read was logged at Metadata with 200, and the value never appeared in the log. The impersonated read was logged as `kubernetes-admin as mallory`, 403. The ConfigMap was logged at RequestResponse with its value. There were 0 pod events. |
| 3. Deny policy | In `audit-demo`, `alpine:latest` and `alpine` were rejected, while `alpine:3.22` was accepted. In `sandbox`, `alpine:latest` was accepted. |
| 4. Warn/Audit policy | The unlabelled Deployment got a warning and was still created. The audit event carried the validation_failure annotation. The labelled Deployment got no warning. |
