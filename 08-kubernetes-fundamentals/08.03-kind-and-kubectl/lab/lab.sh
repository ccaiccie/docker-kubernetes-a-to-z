#!/usr/bin/env bash
# Lesson 08.03 lab: kind and kubectl essentials.
# Creates two kind clusters, "kk" and "kk2", in ONE kubeconfig file in work/ (never ~/.kube/config).
# Publishes 127.0.0.1:8190 (a NodePort, via kind) and uses 127.0.0.1:8191 for port-forward.
# Needs: docker, kind, kubectl, curl, jq on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl curl jq; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
now() { date +%s.%N; }
secs() { printf '%.1f' "$(echo "$2 - $1" | bc)"; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"

step "1. kind: two clusters, one kubeconfig"
s=$(now); kd create cluster --name kk --image "$NODE_IMAGE" --config "$LAB/k8s/kind-main.yaml" --wait 180s >/dev/null 2>&1; e=$(now)
rec create_kk_s "$(secs "$s" "$e")"
s=$(now); kd create cluster --name kk2 --image "$NODE_IMAGE" --config "$LAB/k8s/kind-second.yaml" --wait 180s >/dev/null 2>&1; e=$(now)
rec create_kk2_s "$(secs "$s" "$e")"
rec kind_clusters "$(kd get clusters | grep -E '^kk2?$' | sort | paste -sd, -)"
rec kind_nodes_kk "$(kd get nodes --name kk | paste -sd, -)"
rec node_containers "$(dk ps --filter label=io.x-k8s.kind.cluster --format '{{.Names}}' | grep -E '^kk2?-' | sort | paste -sd, -)"
rec host_port_mapping "$(dk port kk-control-plane 30080/tcp)"
loaded() { dk exec kk-control-plane crictl images -o json | jq -r '[.images[].repoTags[]? | select(test("nginx:alpine|alpine:latest"))] | sort | join(",")'; }
for _ in 1 2 3; do
  kd load docker-image nginx:alpine alpine:latest --name kk >>"$W/kind-load.log" 2>&1 || true
  [ "$(loaded)" = "docker.io/library/alpine:latest,docker.io/library/nginx:alpine" ] && break; sleep 2
done
rec loaded_images "$(loaded)"

step "2. Contexts: which cluster am I talking to?"
rec contexts "$(k config get-contexts -o name | sort | paste -sd, -)"
rec current_context_after_create "$(k config current-context)"
k config use-context kind-kk >/dev/null
rec current_context_after_use "$(k config current-context)"
rec nodes_via_context_flag "$(k --context kind-kk2 get nodes -o name | paste -sd, -)"
rec api_servers "$(k config view -o jsonpath='{range .clusters[*]}{.name}={.cluster.server}{"\n"}{end}' | sed 's/:[0-9]*$/:<port>/' | sort | paste -sd, -)"

step "3. Imperative commands: create, get, describe"
k create deployment kk-web --image=nginx:alpine --replicas=2 >/dev/null
k rollout status deploy/kk-web --timeout=120s >/dev/null
rec get_pods_count "$(k get pods -l app=kk-web --no-headers | wc -l)"
rec get_show_labels "$(k get pods -l app=kk-web --show-labels --no-headers | awk '{print $NF}' | head -1 | tr ',' '\n' | grep -c '^app=kk-web$')"
rec wide_has_node_column "$(k get pods -l app=kk-web -o wide | head -1 | grep -o -E 'IP +NODE' | tr -s ' ')"
P1=$(k get pods -l app=kk-web -o jsonpath='{.items[0].metadata.name}')
rec describe_events "$(k describe pod "$P1" | sed -n '/^Events:/,$p' | grep -o -E '(Scheduled|Pulled|Created|Started)' | sort -u | paste -sd, -)"
rec describe_many_has_events "$(k describe pod -l app=kk-web | grep -c '^Events:' || true)"
rec describe_image "$(k describe deploy kk-web | awk '/Image:/{print $2; exit}')"

step "4. Output formats"
rec out_name "$(k get deploy -o name)"
rec out_jsonpath_replicas "$(k get deploy kk-web -o jsonpath='{.spec.replicas}/{.status.readyReplicas}')"
rec out_json_jq "$(k get pods -l app=kk-web -o json | jq -r '[.items[].status.phase] | unique | join(",")')"
rec out_custom_columns "$(k get pods -l app=kk-web -o custom-columns=NAME:.metadata.name,PHASE:.status.phase,NODE:.spec.nodeName --no-headers | awk '{print $2"@"$3}' | sort -u | paste -sd, -)"
rec out_yaml_kind "$(k get deploy kk-web -o yaml | awk '/^kind:/{print $2}')"

step "5. Inside pods: logs, exec, port-forward, run"
POD=$(k get pods -l app=kk-web -o jsonpath='{.items[0].metadata.name}')
k exec "$POD" -- wget -q -O /dev/null http://127.0.0.1/hello-from-exec 2>/dev/null || true
rec exec_hostname_is_pod "$( [ "$(k exec "$POD" -- hostname)" = "$POD" ] && echo yes || echo no)"
rec logs_show_request "$(k logs "$POD" --tail=5 | grep -c 'GET /hello-from-exec' || true)"
k port-forward "pod/$POD" 8191:80 >"$W/pf.log" 2>&1 &
PF=$!; for _ in $(seq 40); do curl -s -m 1 -o /dev/null http://127.0.0.1:8191/ && break; sleep 0.25; done
rec port_forward_http "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8191/)"
kill $PF 2>/dev/null; wait $PF 2>/dev/null || true
rec run_once "$(k run kk-once --image=alpine:latest --image-pull-policy=IfNotPresent --restart=Never --rm -i --quiet -- echo hello from a one-off pod 2>/dev/null)"
rec run_once_cleaned "$(k get pod kk-once >/dev/null 2>&1 && echo still-there || echo removed)"

step "6. Expose it: a NodePort reachable through kind's port mapping"
k expose deploy kk-web --type=NodePort --port=80 --name=kk-web >/dev/null
k patch svc kk-web -p '{"spec":{"ports":[{"port":80,"targetPort":80,"nodePort":30080}]}}' >/dev/null
for _ in $(seq 40); do curl -s -m 1 -o /dev/null http://127.0.0.1:8190/ && break; sleep 0.25; done
rec nodeport_from_host "$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8190/)"
rec svc_type_port "$(k get svc kk-web -o jsonpath='{.spec.type}:{.spec.ports[0].nodePort}')"

step "7. Help built in: explain and api-resources"
rec explain_replicas "$(k explain deployment.spec.replicas | grep -A1 '^DESCRIPTION' | tail -1 | sed 's/^ *//; s/\. .*/./')"
rec api_resources_count "$(k api-resources --no-headers | wc -l)"
rec api_resources_deploy "$(k api-resources --no-headers | awk '$1=="deployments"{print $1","$2","$3","$NF}')"
rec can_i_delete_nodes "$(k auth can-i delete nodes)"

step "8. From imperative to declarative"
k create deployment kk-api --image=nginx:alpine --replicas=1 --dry-run=client -o yaml > "$W/kk-api.yaml"
rec dry_run_created_nothing "$(k get deploy kk-api >/dev/null 2>&1 && echo exists || echo none)"
rec generated_yaml_kind "$(awk '/^kind:/{print $2}' "$W/kk-api.yaml")"
k apply -f "$W/kk-api.yaml" >/dev/null
sed -i 's/replicas: 1/replicas: 3/' "$W/kk-api.yaml"
set +e; k diff -f "$W/kk-api.yaml" > "$W/diff.txt" 2>&1; rc=$?; set -e
rec diff_exit_code "$rc"
rec diff_shows "$(grep -E '^[-+] +replicas:' "$W/diff.txt" | tr -s ' ' | paste -sd' ' -)"
rec server_dry_run "$(k apply -f "$W/kk-api.yaml" --dry-run=server | sed 's/ (server dry run)//')"
rec replicas_after_dry_run "$(k get deploy kk-api -o jsonpath='{.spec.replicas}')"
sed 's/replicas: 3/replicas: three/; 0,/name: kk-api$/s//name: kk-bad/' "$W/kk-api.yaml" > "$W/kk-api-bad.yaml"
rec invalid_rejected "$(k apply -f "$W/kk-api-bad.yaml" --dry-run=server 2>&1 | grep -o -m1 'cannot unmarshal string into Go struct field [^ ]* of type int32' || true)"
k apply -f "$W/kk-api.yaml" >/dev/null; k rollout status deploy/kk-api --timeout=120s >/dev/null
rec replicas_after_apply "$(k get deploy kk-api -o jsonpath='{.status.readyReplicas}')"
k delete -f "$W/kk-api.yaml" >/dev/null
rec deleted "$(k get deploy kk-api >/dev/null 2>&1 && echo exists || echo gone)"

echo
echo "Results saved to $OUT. Run ./verify.sh next. Both clusters are still running:"
echo "   export KUBECONFIG=$KUBECONFIG; kubectl config get-contexts"
echo "Run ./cleanup.sh to delete them."
