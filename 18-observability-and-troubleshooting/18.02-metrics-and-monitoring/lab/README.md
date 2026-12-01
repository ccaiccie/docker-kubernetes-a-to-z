# Lab 18.02: Metrics and Monitoring

Kubernetes metrics read directly, without a monitoring stack, on a two-node kind cluster called `mon1`. The lab covers:
- the API server's Prometheus-format metrics: counters, gauges, histograms and stability levels
- kubelet, cAdvisor and probe metrics through the node proxy
- who may read `/metrics` (a ClusterRole with `nonResourceURLs`)
- a tiny app that exposes its own metrics
- metrics-server v0.9.1, the Metrics API and `kubectl top`

## What it needs

- Linux with Docker, plus `jq`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/). I used kind v0.33.0 and kubectl v1.37.3.
- Images: `alpine:latest`, `registry.k8s.io/metrics-server/metrics-server:v0.9.1` and `kindest/node:v1.37.0`. The metrics-server manifest is included in `k8s/`.
- No ports are published. Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 21 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## What I measured (3 runs, 21/21 each)

| Step | Result |
|---|---|
| 1. API server metrics | over 100 families; `apiserver_request_total` is a counter, `[STABLE]`, labels code, component, dry_run, group, resource, scope, subresource, verb, version |
| 2. types | 50 × `kubectl get pods` → counter +50; `apiserver_request_duration_seconds` histogram, 24 buckets, `+Inf` = count; `process_resident_memory_bytes` gauge |
| 3. node metrics | `kubelet_running_pods` matches the API; cAdvisor `container_cpu_usage_seconds_total` grows; `prober_probe_total{probe_type="Readiness",result="successful"}` |
| 4. access | sa/nobody: no, raw request Forbidden; sa/prometheus with the docs' ClusterRole: yes |
| 5. app metrics | `lab_scrapes_total` counter and `lab_queue_depth` gauge; counter rose by the scrapes in between |
| 6. Metrics API | before: "Metrics API not available"; after metrics-server: `v1beta1.metrics.k8s.io` Available, `kubectl top pod busy` CPU > 0; NodeMetrics and PodMetrics |

## Try next

- `kubectl get --raw /metrics | grep STABLE | head`
- Read `apiserver_request_total` twice, ten seconds apart, and compute a rate.
- Make the busy pod's readiness probe fail and watch `prober_probe_total` change.
- Add a histogram to the app's script.
