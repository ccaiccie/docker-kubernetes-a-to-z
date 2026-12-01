#!/usr/bin/env bash
# Checks results.txt from ./lab.sh. Exit code 0 only if every check passes.
cd "$(dirname "$0")"
R=results.txt
[ -f "$R" ] || { echo "run ./lab.sh first"; exit 1; }
pass=0; fail=0
v() { grep -m1 "^$1=" "$R" | cut -d= -f2-; }
ok() { echo "PASS  $1"; pass=$((pass+1)); }
no() { echo "FAIL  $1 (got '$2')"; fail=$((fail+1)); }
check() { if [ "$(v "$1")" = "$2" ]; then ok "$3"; else no "$3" "$(v "$1")"; fi; }
has() { if v "$1" | grep -q -- "$2"; then ok "$3"; else no "$3" "$(v "$1")"; fi; }
lt() { if awk -v a="$(v "$1")" -v b="$2" 'BEGIN{exit !(a!="" && a<b)}'; then ok "$3 ($(v "$1") s)"; else no "$3" "$(v "$1")"; fi; }
lt create_kk_s 180 "kind created cluster kk"
lt create_kk2_s 180 "kind created cluster kk2"
check kind_clusters "kk,kk2" "kind get clusters lists both"
check kind_nodes_kk kk-control-plane "kind get nodes"
check node_containers "kk2-control-plane,kk-control-plane" "each node is a Docker container"
check host_port_mapping "127.0.0.1:8190" "extraPortMappings published 127.0.0.1:8190"
check loaded_images "docker.io/library/alpine:latest,docker.io/library/nginx:alpine" "kind load put both images in the node"
check contexts "kind-kk,kind-kk2" "one kubeconfig, two contexts"
check current_context_after_create kind-kk2 "the last cluster created becomes current"
check current_context_after_use kind-kk "use-context switches it"
check nodes_via_context_flag node/kk2-control-plane "--context reaches the other cluster for one command"
check api_servers "kind-kk2=https://127.0.0.1:<port>,kind-kk=https://127.0.0.1:<port>" "each context points at its own API server"
check get_pods_count 2 "create deployment made 2 pods"
check get_show_labels 1 "--show-labels shows app=kk-web"
check wide_has_node_column "IP NODE" "-o wide adds IP and NODE"
check describe_events "Created,Pulled,Scheduled,Started" "describe shows the pod's events"
check describe_many_has_events 0 "...but not when it matches several pods"
check describe_image nginx:alpine "describe shows the image"
check out_name deployment.apps/kk-web "-o name"
check out_jsonpath_replicas 2/2 "-o jsonpath"
check out_json_jq Running "-o json | jq"
check out_custom_columns Running@kk-control-plane "-o custom-columns"
check out_yaml_kind Deployment "-o yaml"
check exec_hostname_is_pod yes "exec runs inside the pod"
[ "$(v logs_show_request)" -ge 1 ] 2>/dev/null && ok "logs show the request made with exec" || no "logs" "$(v logs_show_request)"
check port_forward_http 200 "port-forward reaches the pod"
check run_once "hello from a one-off pod" "run --rm -i runs a one-off pod"
check run_once_cleaned removed "...and removes it"
check nodeport_from_host 200 "the NodePort answers on 127.0.0.1:8190"
check svc_type_port NodePort:30080 "Service type NodePort on 30080"
check explain_replicas "Number of desired pods." "explain documents spec.replicas"
[ "$(v api_resources_count)" -gt 40 ] 2>/dev/null && ok "api-resources lists $(v api_resources_count) types" || no "api-resources" "$(v api_resources_count)"
check api_resources_deploy "deployments,deploy,apps/v1,Deployment" "deployments: short name deploy, apps/v1"
check can_i_delete_nodes yes "kind's kubeconfig is cluster-admin"
check dry_run_created_nothing none "--dry-run=client creates nothing"
check generated_yaml_kind Deployment "...but writes YAML"
check diff_exit_code 1 "kubectl diff exits 1 when there's a change"
check diff_shows "- replicas: 1 + replicas: 3" "...and shows it"
check server_dry_run "deployment.apps/kk-api configured" "--dry-run=server validates on the server"
check replicas_after_dry_run 1 "...without changing anything"
has invalid_rejected "cannot unmarshal string into Go struct field" "the server rejects replicas: three"
check replicas_after_apply 3 "apply makes it real"
check deleted gone "delete -f removes it"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
