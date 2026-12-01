#!/usr/bin/env bash
# Checks results.txt from ./lab.sh. Exit code 0 only if every check passes.
cd "$(dirname "$0")"
R=results.txt
[ -f "$R" ] || { echo "run ./lab.sh first"; exit 1; }
pass=0; fail=0
v() { grep -m1 "^$1=" "$R" | cut -d= -f2-; }
check() { if [ "$(v "$1")" = "$2" ]; then echo "PASS  $3"; pass=$((pass+1)); else echo "FAIL  $3 (got '$(v "$1")', want '$2')"; fail=$((fail+1)); fi; }
check json_trailing_comma_exit 5 "JSON rejects a trailing comma"
check json_comment_exit 5 "JSON rejects comments"
check json_single_quotes_exit 5 "JSON rejects single-quoted strings"
check yaml_equals_json True "pod.yaml and pod.json load as identical data"
check json_parsed_as_yaml True "a YAML parser reads the JSON file unchanged"
check gotcha_country "bool:False" "unquoted NO became the boolean false"
check gotcha_zip "int:668" "unquoted 01234 became the octal number 668"
check gotcha_version_q "str:'1.10'" "quoted \"1.10\" stayed a string"
check tabs_error "found character '\t' that cannot start any token" "a tab in indentation is a parse error"
check misindented '{"spec":{"containers":[{"name":"web"}],"image":"nginx:alpine"}}' "two missing spaces moved image out of the container"
check multi_docs 3 "--- splits one file into three documents"
check api_create 201 "POST creates a resource: 201 Created"
check api_create_again "409 AlreadyExists" "creating the same name again: 409 AlreadyExists"
check api_wrong_type "415 UnsupportedMediaType" "a text/plain body: 415 Unsupported Media Type"
check api_post_twice_jobs 2 "the same POST twice made two objects (not idempotent)"
check api_put2 "$(v api_put1)" "the same PUT twice left the same object and version (idempotent)"
check api_put_stale "409 Conflict" "a PUT with an old resourceVersion: 409 Conflict"
check api_merge_patch '200 {"size":5}' "merge patch: null deleted color, size replaced"
check api_delete_again "404 NotFound" "a second DELETE finds nothing: 404"
check docker_create 201 "Docker API created a container: 201"
check docker_cli_logs "hello from the Docker API" "docker logs shows the API-created container's output"
check docker_delete 204 "Docker API deleted it: 204 No Content"
check k8s_deployment_nginx_deployment "POST /apis/apps/v1/namespaces/default/deployments" "apps/v1 Deployment maps to /apis/apps/v1/..."
echo "INFO  Docker API version $(v docker_api_version), CLI uses $(v docker_cli_api_version)"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
