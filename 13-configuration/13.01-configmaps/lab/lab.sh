#!/usr/bin/env bash
# Lesson 13.01 lab: ConfigMaps. Four ways to create one, environment variables vs files, missing
# and optional keys, how updates reach running pods (env, volume, subPath), rolling out a config
# change, immutable ConfigMaps, the 1 MiB limit and the same-namespace rule. Creates the kind
# cluster "cm" (1 node). No ports published.
# Needs: docker, kind, kubectl, jq on PATH.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt; K8S=$LAB/k8s; F=$LAB/files
export KUBECONFIG=$W/kubeconfig
NODE_IMAGE=kindest/node:v1.37.0@sha256:a1ed56cfb0e7b93589bdf97c8cd566405a265939e3620fc4f5de89adff580ae5
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
for c in docker kind kubectl jq; do command -v $c >/dev/null || { echo "missing: $c"; exit 1; }; done
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "KUBECONFIG=$(printf '%q' "$KUBECONFIG") kind $(printf '%q ' "$@")"; fi; }
k() { kubectl "$@"; }
keys() { k get cm "$1" -o json | jq -r '[(.data // {} | keys[]), (.binaryData // {} | keys[])] | join(",")'; }
web() { k exec deploy/web -- wget -q -T 2 -O- http://127.0.0.1:8080/ 2>/dev/null; }

for img in nginx:alpine alpine:latest "$NODE_IMAGE"; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "${img%@*}" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W"
dk network inspect kind >/dev/null 2>&1 || touch "$LAB/.created-kind-network"
for try in 1 2 3; do  # a busy machine can make kubeadm time out
  kd create cluster --name cm --image "$NODE_IMAGE" --config "$K8S/kind.yaml" --wait 180s >"$W/kind-create.log" 2>&1 && break
  [ $try = 3 ] && { echo "kind create failed, see $W/kind-create.log"; exit 1; }
  kd delete cluster --name cm >/dev/null 2>&1; sleep 5
done
k wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
[ "$(k get nodes --no-headers | wc -l)" = 1 ] || { echo "the node didn't join: is another kind cluster running? (kubelet: inotify limits)"; exit 1; }
for _ in 1 2 3; do kd load docker-image nginx:alpine alpine:latest --name cm >>"$W/kind-load.log" 2>&1 && break; sleep 2; done

step "1. Four ways to create a ConfigMap"
k create configmap lit --from-literal=GREETING=hello --from-literal=RETRIES=3 >/dev/null
k create configmap fromfile --from-file="$F/default.conf" >/dev/null
k create configmap renamed --from-file=nginx.conf="$F/default.conf" >/dev/null
k create configmap fromenv --from-env-file="$F/app.env" >/dev/null
k apply -f "$K8S/app-config.yaml" >/dev/null
rec keys_from_literal "$(keys lit)"
rec keys_from_file "$(keys fromfile)"
rec keys_from_file_renamed "$(keys renamed)"
rec keys_from_env_file "$(keys fromenv)"
rec keys_from_yaml "$(keys app-config)"
rec literal_value_type "$(k get cm lit -o json | jq -r '.data.RETRIES | type')"
rec has_spec_field "$(k get cm app-config -o json | jq 'has("spec")')"

step "2. Environment variables"
k apply -f "$K8S/pods.yaml" >/dev/null
k wait --for=condition=Ready pod/env-pod pod/vol-pod pod/optional-key --timeout=120s >/dev/null
rec env_APP_COLOR "$(k exec env-pod -- printenv APP_COLOR)"
rec env_APP_MODE "$(k exec env-pod -- printenv APP_MODE)"
rec env_COLOR_from_key "$(k exec env-pod -- printenv COLOR)"
rec env_dotted_key_settings_ini "$(k exec env-pod -- env | grep -c '^settings.ini=' || true)"
for _ in $(seq 30); do R=$(k get pod missing-key -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}'); [ -n "$R" ] && [ "$R" != ContainerCreating ] && break; sleep 1; done
rec missing_key_reason "$R"
rec missing_key_message "$(k get pod missing-key -o jsonpath='{.status.containerStatuses[0].state.waiting.message}')"
k apply -f "$K8S/cmd.yaml" >/dev/null
for _ in $(seq 60); do [ "$(k get pod cmd-pod -o jsonpath='{.status.phase}')" = Succeeded ] && break; sleep 1; done
rec command_expansion "$(k logs cmd-pod)"
rec optional_key_pod "$(k get pod optional-key -o jsonpath='{.status.phase}') DB_HOST=$(k exec optional-key -- sh -c 'echo ${DB_HOST:-unset}')"

step "3. Files from a volume"
rec volume_files "$(k exec vol-pod -- ls /config | paste -sd,)"
rec volume_file_content "$(k exec vol-pod -- cat /config/APP_COLOR)"
rec volume_items_path "$(k exec vol-pod -- sh -c 'ls /some; ls /some/conf' | paste -sd,)"
rec volume_is_symlink_to_data "$(k exec vol-pod -- readlink /config/APP_COLOR)"
rec volume_data_link "$(k exec vol-pod -- readlink /config/..data | sed 's/[0-9]/N/g')"
D1=$(k exec vol-pod -- readlink /config/..data)
rec volume_read_only "$(k exec vol-pod -- sh -c 'echo x > /config/APP_COLOR' >/dev/null 2>&1 && echo writable || echo read-only)"
rec subpath_file_first_line "$(k exec vol-pod -- head -1 /etc/app/settings.ini)"

step "4. Updating a ConfigMap that pods are using"
k patch cm app-config --type merge -p '{"data":{"APP_COLOR":"green","settings.ini":"[server]\nport=9090\nworkers=8\n"}}' >/dev/null
T0=$(date +%s); VOLT=timeout
for _ in $(seq 180); do [ "$(k exec vol-pod -- cat /config/APP_COLOR)" = green ] && { VOLT=$(( $(date +%s) - T0 )); break; }; sleep 1; done
rec volume_update_seconds "$VOLT"
rec volume_data_link_changed "$( [ "$(k exec vol-pod -- readlink /config/..data)" != "$D1" ] && echo yes || echo no)"
rec volume_settings_updated "$(k exec vol-pod -- grep -c 'port=9090' /config/settings.ini)"
rec items_projection_updated "$(k exec vol-pod -- grep -c 'port=9090' /some/conf/app.ini)"
rec subpath_updated "$(k exec vol-pod -- grep -c 'port=9090' /etc/app/settings.ini || true)"
rec env_after_update "$(k exec env-pod -- printenv APP_COLOR)"
k delete pod env-pod --wait=true >/dev/null; k apply -f "$K8S/pods.yaml" >/dev/null 2>&1; k wait --for=condition=Ready pod/env-pod --timeout=120s >/dev/null
rec env_after_pod_recreated "$(k exec env-pod -- printenv APP_COLOR)"

step "5. Rolling out a config change"
k create configmap web-conf --from-file="$F/default.conf" >/dev/null
k apply -f "$K8S/web.yaml" >/dev/null; k rollout status deploy/web --timeout=120s >/dev/null
rec web_v1 "$(web)"
POD1=$(k get pods -l app=web -o jsonpath='{.items[0].metadata.name}')
sed 's/v1/v2/' "$F/default.conf" > "$W/default-v2.conf"
k create configmap web-conf --from-file=default.conf="$W/default-v2.conf" --dry-run=client -o yaml | k apply -f - >/dev/null
for _ in $(seq 180); do k exec "$POD1" -- grep -q v2 /etc/nginx/conf.d/default.conf 2>/dev/null && break; sleep 1; done
rec web_file_updated "$(k exec "$POD1" -- grep -c v2 /etc/nginx/conf.d/default.conf)"
rec web_still_serves "$(web)"
rec web_pod_unchanged "$( [ "$(k get pods -l app=web -o jsonpath='{.items[0].metadata.name}')" = "$POD1" ] && echo yes || echo no)"
k rollout restart deploy/web >/dev/null; k rollout status deploy/web --timeout=120s >/dev/null
for _ in $(seq 20); do [ "$(k get pods -l app=web --no-headers | wc -l)" = 1 ] && break; sleep 1; done
rec web_after_rollout_restart "$(web)"

step "6. Immutable ConfigMaps"
k apply -f "$K8S/immutable.yaml" >/dev/null
rec immutable_patch "$(k patch cm frozen --type merge -p '{"data":{"release":"2026.12"}}' 2>&1 | grep -o 'field is immutable when `immutable` is set' | head -1)"
rec immutable_unset "$(k patch cm frozen --type merge -p '{"immutable":false}' 2>&1 | grep -o 'field is immutable when `immutable` is set' | head -1)"
k delete cm frozen >/dev/null; sed 's/2026.11/2026.12/' "$K8S/immutable.yaml" | k apply -f - >/dev/null
rec immutable_replaced "$(k get cm frozen -o jsonpath='{.data.release}')"

step "7. Limits and namespaces"
head -c 1100000 /dev/zero | tr '\0' 'a' > "$W/big.txt"
rec too_big "$(k create configmap big --from-file="$W/big.txt" 2>&1 | grep -o 'Too long: may not be more than [0-9]* bytes\|must have at most [0-9]* bytes' | head -1)"
head -c 1000000 /dev/zero | tr '\0' 'a' > "$W/under.txt"
rec under_limit "$(k create configmap under --from-file="$W/under.txt" >/dev/null 2>&1 && echo created || echo rejected)"
k apply -f "$K8S/other-ns.yaml" >/dev/null
for _ in $(seq 30); do R=$(k -n other get pod cross-ns -o jsonpath='{.status.containerStatuses[0].state.waiting.reason}'); [ -n "$R" ] && [ "$R" != ContainerCreating ] && break; sleep 1; done
rec cross_namespace_reason "$R"
rec cross_namespace_message "$(k -n other get pod cross-ns -o jsonpath='{.status.containerStatuses[0].state.waiting.message}')"

step "8. Same manifest, two environments; and binary data"
for ns in dev prod; do k create namespace $ns >/dev/null; done
k -n dev create configmap settings --from-literal=APP_MODE=development --from-literal=DATABASE_HOST=localhost >/dev/null
k -n prod create configmap settings --from-literal=APP_MODE=production --from-literal=DATABASE_HOST=db.prod.svc.cluster.local >/dev/null
for ns in dev prod; do k -n $ns apply -f "$K8S/envs.yaml" >/dev/null; done
for ns in dev prod; do k -n $ns rollout status deploy/greeter --timeout=120s >/dev/null; done
for ns in dev prod; do for _ in $(seq 20); do L=$(k -n $ns logs deploy/greeter 2>/dev/null | head -1); [ -n "$L" ] && break; sleep 1; done; rec "greeter_$ns" "$L"; done
rec greeter_same_image "$( [ "$(k -n dev get deploy greeter -o jsonpath='{.spec.template.spec.containers[0].image}')" = "$(k -n prod get deploy greeter -o jsonpath='{.spec.template.spec.containers[0].image}')" ] && echo yes || echo no)"
printf 'binary\000data\377\376 for the lab\n' | gzip -9n > "$W/blob.gz"
k create configmap blobs --from-file=blob.gz="$W/blob.gz" --from-literal=note=text >/dev/null
rec binary_key_location "$(k get cm blobs -o json | jq -r '"data=" + ((.data // {}) | keys | join(",")) + " binaryData=" + ((.binaryData // {}) | keys | join(","))')"
k run blobreader --image=alpine:latest --restart=Never --overrides='{"spec":{"containers":[{"name":"blobreader","image":"alpine:latest","command":["sha256sum","/b/blob.gz"],"volumeMounts":[{"name":"b","mountPath":"/b"}]}],"volumes":[{"name":"b","configMap":{"name":"blobs"}}]}}' >/dev/null
for _ in $(seq 60); do [ "$(k get pod blobreader -o jsonpath='{.status.phase}')" = Succeeded ] && break; sleep 1; done
rec binary_file_identical "$( [ "$(k logs blobreader | awk '{print $1}')" = "$(sha256sum "$W/blob.gz" | awk '{print $1}')" ] && echo yes || echo no)"

echo; echo "results in $OUT"
