# Lab 18.01: Logs, Events and Describe

The first three troubleshooting tools, on a one-node kind cluster. The lab covers:
- container logs and their options
- where the kubelet keeps logs and how it rotates them
- logs of a crashed container, and termination messages
- logs that are never captured, and logs that disappear with their pod
- events and their lifetime
- describe
- the logs of the control plane and the kubelet

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/) on your PATH. I used kind v0.33.0 and kubectl v1.37.3.
- Images: `alpine:latest` and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- No ports are published. The `badimage` pod points at `registry.invalid`, a name that can't resolve, so nothing is downloaded.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 3 minutes
./verify.sh    # 33 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## Files in k8s/

- `chatty.yaml`: container `app` writes to stdout and stderr every second; container `filelogger` writes to a file
- `crasher.yaml`: `crasher` exits 3 with a FATAL line; `crasher-msg` is the same, with `terminationMessagePolicy: FallbackToLogsOnError`
- `broken.yaml`: `badimage` (an image that can't be pulled) and `missingcm` (a ConfigMap that doesn't exist)

## What I measured (3 runs, 33/33 each)

| Step | Result |
|---|---|
| 1. logs | Output showed `Defaulted container "app" out of: app, filelogger`, with stdout and stderr interleaved. `--tail`, `--timestamps` and `--since` behaved as documented. `filelogger` showed 0 lines in kubectl logs, but its file kept growing. |
| 2. node | Logs are at `/var/log/pods/default_chatty_<UID>/app/0.log` in CRI format, with a link in `/var/log/containers`. The kubelet uses `containerLogMaxSize=10Mi` and `containerLogMaxFiles=5`. |
| 3. crashes | Last state `Error`, exit 3. `--previous` showed the FATAL line. The default termination message was empty, while FallbackToLogsOnError recorded the FATAL line. |
| 4. delete | `pods "crasher" not found` |
| 5. events | `badimage` went Scheduled, Pulling, Failed, BackOff. `missingcm` got FailedMount (`configmap "does-not-exist" not found`). Warning events came from exactly badimage, crasher and missingcm. `kubectl events --for` worked, and `--event-ttl` was not set (default 1 h). |
| 6. describe | Sections: Name, Namespace, Node, Status, Containers, Conditions, Volumes, Events. ContainerCreating, with FailedMount in Events. |
| 7. system | The API server's logs came through kubectl logs, and the scheduler is a static pod. The kubelet logs to journald, and no kubelet pod exists. |
