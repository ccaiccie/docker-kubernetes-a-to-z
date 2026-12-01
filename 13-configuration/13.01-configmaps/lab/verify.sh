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
between() { x=$(v "$1"); if [ "$x" -ge "$2" ] 2>/dev/null && [ "$x" -le "$3" ]; then ok "$4"; else no "$4" "$x"; fi; }
check keys_from_literal GREETING,RETRIES "--from-literal: one key per literal"
check keys_from_file default.conf "--from-file: key = file name"
check keys_from_file_renamed nginx.conf "--from-file=key=path renames the key"
check keys_from_env_file FEATURE_SEARCH,LOG_LEVEL "--from-env-file: one key per line, comments skipped"
check keys_from_yaml APP_COLOR,APP_MODE,settings.ini "YAML: property-like and file-like keys"
check literal_value_type string "values are strings (3 is \"3\")"
check has_spec_field false "a ConfigMap has data, not spec"
check env_APP_COLOR blue "envFrom: APP_COLOR"
check env_APP_MODE production "envFrom: APP_MODE"
check env_COLOR_from_key blue "valueFrom: one key under a new name"
check env_dotted_key_settings_ini 1 "envFrom also exported the key settings.ini"
check missing_key_reason CreateContainerConfigError "missing required key: CreateContainerConfigError"
check missing_key_message "couldn't find key DB_HOST in ConfigMap default/app-config" "...with a clear message"
check command_expansion 'color=blue mode=production missing=$(NOT_DEFINED)' 'substitution expanded by Kubernetes; unknown names left as written'
check optional_key_pod "Running DB_HOST=unset" "optional: true: pod runs, variable unset"
check volume_files APP_COLOR,APP_MODE,settings.ini "volume: one file per key"
check volume_file_content blue "file content = value"
check volume_items_path "conf,app.ini" "items: only settings.ini, at conf/app.ini"
check volume_is_symlink_to_data "..data/APP_COLOR" "files are symlinks into ..data"
check volume_data_link "..NNNN_NN_NN_NN_NN_NN.NNNNNNNNNN" "..data points to a timestamped directory"
check volume_read_only read-only "mounted read-only"
check subpath_file_first_line "[server]" "subPath: a single file"
between volume_update_seconds 1 150 "volume files updated in place (within the kubelet's sync)"
check volume_data_link_changed yes "the update swapped ..data to a new directory"
check volume_settings_updated 1 "...settings.ini too"
check items_projection_updated 1 "...and the items projection"
check subpath_updated 0 "subPath file NOT updated"
check env_after_update blue "env var NOT updated in the running pod"
check env_after_pod_recreated green "...only in a new pod"
check web_v1 "greeting=hello from v1" "nginx config from a ConfigMap"
check web_file_updated 1 "after the update the file changed"
check web_still_serves "greeting=hello from v1" "...but nginx still serves the old config"
check web_pod_unchanged yes "...and nothing restarted"
check web_after_rollout_restart "greeting=hello from v2" "rollout restart picks up v2"
check immutable_patch 'field is immutable when `immutable` is set' "immutable: data can't change"
check immutable_unset 'field is immutable when `immutable` is set' "...nor can immutable be switched off"
check immutable_replaced 2026.12 "delete and recreate to change it"
check too_big "Too long: may not be more than 1048576 bytes" "over 1 MiB: rejected"
check under_limit created "just under 1 MiB: accepted"
check cross_namespace_reason CreateContainerConfigError "ConfigMap in another namespace: can't be used"
check cross_namespace_message 'configmap "app-config" not found' "...not found in the pod's namespace"
check greeter_dev "mode=development db=localhost" "dev namespace: dev settings"
check greeter_prod "mode=production db=db.prod.svc.cluster.local" "prod namespace: prod settings"
check greeter_same_image yes "...from the same manifest and image"
check binary_key_location "data=note binaryData=blob.gz" "non-UTF-8 file goes to binaryData"
check binary_file_identical yes "mounted binary file is byte-for-byte identical"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
