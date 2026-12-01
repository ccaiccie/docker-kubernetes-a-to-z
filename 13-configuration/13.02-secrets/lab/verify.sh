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
ge() { if [ "$(v "$1")" -ge "$2" ] 2>/dev/null; then ok "$3"; else no "$3" "$(v "$1")"; fi; }
check type_db-creds 'Opaque keys=password,username' 'Opaque from YAML stringData'
check type_basic 'kubernetes.io/basic-auth keys=password,username' 'basic-auth type'
check type_api-token 'Opaque keys=token' 'generic from a literal'
check type_demo-tls 'kubernetes.io/tls keys=tls.crt,tls.key' 'TLS type: tls.crt and tls.key'
check type_regcred 'kubernetes.io/dockerconfigjson keys=.dockerconfigjson' 'docker-registry type'
check bad_tls 'data[tls.key]: Required value' 'TLS Secret without tls.key: rejected'
check stringdata_stored_as 'data (base64)' 'stringData is stored as base64 data'
check data_password_field 'bm90LWEtcmVhbC1wYXNzd29yZC0xMjM0' 'the data field is base64'
check decoded 'not-a-real-password-1234' 'base64 -d recovers it: not encryption'
check describe_shows_value 0 'describe shows sizes, not values'
check describe_shows_size 'password: 24 bytes' '...24 bytes'
check etcd_prefix_before 'k8s (unencrypted protobuf)' 'etcd before: unencrypted'
ge etcd_plaintext_before 1 '...password readable in etcd'
ge apiserver_restart_seconds 1 'API server restarted with the encryption config'
check apiserver_has_flag 1 '...--encryption-provider-config set'
check etcd_prefix_new_secret 'k8s:enc:secretbox:v1:key1' 'new Secret: k8s:enc:secretbox:v1:key1'
check etcd_plaintext_new_secret 0 '...no plaintext in etcd'
ge etcd_plaintext_old_secret_still 1 'old Secret still plaintext until rewritten'
check etcd_prefix_old_after_rewrite 'k8s:enc:secretbox:v1:key1' 'after get | replace: encrypted'
check etcd_plaintext_old_after_rewrite 0 '...no plaintext'
check api_still_returns_value 'not-a-real-password-1234' 'the API still returns the value'
check env_value 'not-a-real-password-1234' 'secretKeyRef env var'
check file_value 'not-a-real-password-1234' 'secret volume file'
check volume_fs_type tmpfs 'secret volume is tmpfs'
check file_mode 400 'defaultMode 0400'
check other_container_sees_secret 0/0 'the other container sees neither'
check describe_pod_shows_value 0 'describe pod: no value'
check describe_pod_shows_reference "<set to the key 'password' in secret 'db-creds'>" '...only a reference'
check pod_spec_contains_value 0 'pod spec holds no value'
check dev_can_get_secrets no 'dev: get secrets = no'
check dev_can_create_pods yes 'dev: create pods = yes'
check dev_get_secret_directly Forbidden 'dev: kubectl get secret → Forbidden'
check dev_reads_secret_via_pod 'not-a-real-password-1234' 'dev reads it anyway via a pod'
check lister_can_get no 'lister: get = no'
check lister_can_list yes 'lister: list = yes'
check lister_get_one Forbidden 'lister: get one → Forbidden'
check lister_list_reveals_value 'not-a-real-password-1234' 'lister: list returns the data'
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
