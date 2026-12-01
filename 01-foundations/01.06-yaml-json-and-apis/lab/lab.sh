#!/usr/bin/env bash
# Lesson 01.06 lab: YAML, JSON and APIs.
# Needs: jq, curl, python3 with PyYAML (Ubuntu: sudo apt install jq python3-yaml), Docker.
# Starts one local process (the toy API on 127.0.0.1:8097) and one short-lived
# container named yja-api-demo. Nothing listens on any address but 127.0.0.1.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
F=$LAB/files
OUT=$LAB/results.txt
PORT=${YJA_PORT:-8097}
API=http://127.0.0.1:$PORT
: > "$OUT"
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
py() { python3 -I "$@"; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
sock() { if [ -w /var/run/docker.sock ]; then curl -s --unix-socket /var/run/docker.sock "$@"; else sg docker -c "curl -s --unix-socket /var/run/docker.sock $(printf '%q ' "$@")"; fi; }

for t in jq curl python3; do command -v $t >/dev/null || { echo "missing $t"; exit 1; }; done
py -c 'import yaml' 2>/dev/null || { echo "PyYAML missing: sudo apt install python3-yaml"; exit 1; }

step "1. JSON: six value types, strict syntax"
jq . "$F/pod.json" >/dev/null && rec json_valid ok
rec json_image "$(jq -r '.spec.containers[0].image' "$F/pod.json")"
rec json_types "$(jq -c 'map_values(type)' "$F/types.json")"
for f in trailing-comma comment single-quotes; do
  set +e; msg=$(jq . "$F/$f.json" 2>&1 >/dev/null); rc=$?; set -e
  echo "   $f.json: $msg"
  rec "json_${f//-/_}_exit" "$rc"
done
rec json_dup_jq "$(jq -c '.replicas' "$F/duplicate-key.json")"
rec json_dup_py "$(py -c 'import json,sys; print(json.load(open(sys.argv[1]))["replicas"])' "$F/duplicate-key.json")"

step "2. YAML and JSON describe the same data"
py - "$F" <<'EOF' | tee -a "$OUT"
import json, sys, yaml
F = sys.argv[1]
y = yaml.safe_load(open(F + "/pod.yaml"))
j = json.load(open(F + "/pod.json"))
print("yaml_equals_json=%s" % (y == j))
print("json_parsed_as_yaml=%s" % (yaml.safe_load(open(F + "/pod.json")) == j))
print("yaml_lines=%d" % len([l for l in open(F + "/pod.yaml") if l.strip() and not l.lstrip().startswith("#")]))
print("json_lines=%d" % len([l for l in open(F + "/pod.json") if l.strip()]))
print("yaml_as_json=%s" % json.dumps(y, separators=(",", ":")))
EOF

step "3. YAML type gotchas (PyYAML follows YAML 1.1)"
py - "$F" <<'EOF' | tee -a "$OUT"
import sys, yaml
d = yaml.safe_load(open(sys.argv[1] + "/gotchas.yaml"))
for k, v in d.items():
    print("gotcha_%s=%s:%r" % (k, type(v).__name__, v))
EOF

step "4. Indentation: tabs are illegal, wrong spaces change the meaning"
py - "$F" <<'EOF' | tee -a "$OUT"
import json, sys, yaml
F = sys.argv[1]
try:
    yaml.safe_load(open(F + "/tabs.yaml"))
    print("tabs_error=none")
except yaml.YAMLError as e:
    print("tabs_error=%s" % str(e).splitlines()[1].strip())
print("misindented=%s" % json.dumps(yaml.safe_load(open(F + "/misindented.yaml")), separators=(",", ":")))
EOF

step "5. Multi-document files, block scalars, anchors"
py - "$F" <<'EOF' | tee -a "$OUT"
import json, sys, yaml
F = sys.argv[1]
docs = list(yaml.safe_load_all(open(F + "/multi.yaml")))
print("multi_docs=%d" % len(docs))
print("multi_kinds=%s" % ",".join(d["kind"] for d in docs))
s = yaml.safe_load(open(F + "/scalars.yaml"))
for k in ("literal", "folded", "literal_strip"):
    print("scalar_%s=%r" % (k, s[k]))
a = yaml.safe_load(open(F + "/anchors.yaml"))
print("anchor_web=%s" % json.dumps(a["web"], separators=(",", ":")))
print("anchor_api=%s" % json.dumps(a["api"], separators=(",", ":")))
EOF

step "6. A REST API: resources, verbs and status codes"
if [ -f "$LAB/.toy_api.pid" ] && kill -0 "$(cat "$LAB/.toy_api.pid")" 2>/dev/null; then kill "$(cat "$LAB/.toy_api.pid")"; sleep 0.5; fi
python3 -I "$LAB/api/toy_api.py" "$PORT" < /dev/null > "$LAB/toy_api.log" 2>&1 &
echo $! > "$LAB/.toy_api.pid"
for _ in $(seq 50); do curl -s "$API/healthz" >/dev/null 2>&1 && break; sleep 0.1; done
W=$API/apis/demo/v1/widgets
code() { curl -s -o /tmp/yja.$$ -w '%{http_code}' "$@"; }
body() { cat /tmp/yja.$$; }
widget() { printf '{"apiVersion":"demo/v1","kind":"Widget","metadata":{"name":"%s"},"spec":{"color":"%s","size":%s}}' "$1" "$2" "$3"; }

rec api_health "$(code "$API/healthz")"
rec api_list_empty "$(code "$W") $(jq -c '[.kind, (.items|length)]' /tmp/yja.$$)"
rec api_create "$(code -X POST -H 'Content-Type: application/json' -d "$(widget blue blue 1)" "$W")"
rec api_create_location "$(curl -s -D - -o /dev/null -X POST -H 'Content-Type: application/json' -d "$(widget green green 2)" "$W" | tr -d '\r' | awk -F': ' 'tolower($1)=="location"{print $2}')"
rec api_create_again "$(code -X POST -H 'Content-Type: application/json' -d "$(widget blue blue 1)" "$W") $(jq -r .reason /tmp/yja.$$)"
rec api_create_yaml "$(code -X POST -H 'Content-Type: application/yaml' --data-binary $'apiVersion: demo/v1\nkind: Widget\nmetadata:\n  name: red\nspec:\n  color: red\n  size: 3\n' "$W")"
rec api_wrong_type "$(code -X POST -H 'Content-Type: text/plain' -d 'hello' "$W") $(jq -r .reason /tmp/yja.$$)"
rec api_bad_json "$(code -X POST -H 'Content-Type: application/json' -d '{"kind": "Widget",}' "$W") $(jq -r .reason /tmp/yja.$$)"
rec api_invalid "$(code -X POST -H 'Content-Type: application/json' -d '{"apiVersion":"demo/v1","kind":"Gadget","metadata":{"name":"x"}}' "$W") $(jq -r .reason /tmp/yja.$$)"
rec api_get_missing "$(code "$W/purple") $(jq -r .reason /tmp/yja.$$)"
rec api_method_not_allowed "$(code -X DELETE "$W") $(jq -r .reason /tmp/yja.$$)"

# POST is not idempotent: the same generateName request twice makes two objects
gen='{"apiVersion":"demo/v1","kind":"Widget","metadata":{"generateName":"job-"},"spec":{"color":"gray","size":1}}'
code -X POST -H 'Content-Type: application/json' -d "$gen" "$W" >/dev/null
code -X POST -H 'Content-Type: application/json' -d "$gen" "$W" >/dev/null
code "$W" >/dev/null
rec api_post_twice_jobs "$(jq '[.items[].metadata.name | select(startswith("job-"))] | length' /tmp/yja.$$)"
rec api_count_before_put "$(jq '.items|length' /tmp/yja.$$)"

# PUT is idempotent: the same full replacement twice leaves one object, same version
code "$W/blue" >/dev/null; rv1=$(jq -r .metadata.resourceVersion /tmp/yja.$$)
rec api_put1 "$(code -X PUT -H 'Content-Type: application/json' -d "$(widget blue navy 4)" "$W/blue") rv=$(jq -r .metadata.resourceVersion /tmp/yja.$$)"
rec api_put2 "$(code -X PUT -H 'Content-Type: application/json' -d "$(widget blue navy 4)" "$W/blue") rv=$(jq -r .metadata.resourceVersion /tmp/yja.$$)"
code "$W" >/dev/null; rec api_count_after_put "$(jq '.items|length' /tmp/yja.$$)"

# Optimistic concurrency: an update that carries an old resourceVersion is refused
stale=$(widget blue teal 9 | jq -c --arg rv "$rv1" '.metadata.resourceVersion=$rv')
rec api_stale_rv "$rv1"
rec api_put_stale "$(code -X PUT -H 'Content-Type: application/json' -d "$stale" "$W/blue") $(jq -r .reason /tmp/yja.$$)"
echo "   message: $(jq -r .message /tmp/yja.$$)"

# PATCH: merge patch (null deletes a field) and JSON patch (operations + pointers)
rec api_merge_patch "$(code -X PATCH -H 'Content-Type: application/merge-patch+json' -d '{"spec":{"color":null,"size":5}}' "$W/blue") $(jq -c .spec /tmp/yja.$$)"
rec api_json_patch "$(code -X PATCH -H 'Content-Type: application/json-patch+json' -d '[{"op":"test","path":"/spec/size","value":5},{"op":"add","path":"/spec/color","value":"gold"}]' "$W/blue") $(jq -c .spec /tmp/yja.$$)"
rec api_json_patch_test_fails "$(code -X PATCH -H 'Content-Type: application/json-patch+json' -d '[{"op":"test","path":"/spec/size","value":99},{"op":"remove","path":"/spec/color"}]' "$W/blue") $(jq -r .reason /tmp/yja.$$)"
rec api_get_yaml "$(curl -s -H 'Accept: application/yaml' "$W/red" | grep -c '^kind: Widget$')"

# DELETE is idempotent in effect: the second call finds nothing to delete
rec api_delete "$(code -X DELETE "$W/green")"
rec api_delete_again "$(code -X DELETE "$W/green") $(jq -r .reason /tmp/yja.$$)"
rm -f /tmp/yja.$$

step "7. The Docker CLI is a client of a REST API"
V=$(sock http://localhost/version | jq -r .ApiVersion)
rec docker_api_version "$V"
rec docker_cli_api_version "$(dk version --format '{{.Server.APIVersion}}')"
if ! dk image inspect alpine:latest >/dev/null 2>&1; then
  dk pull alpine:latest && touch "$LAB/.pulled-alpine"
fi
dk rm -f yja-api-demo >/dev/null 2>&1 || true
create=$(sock -w '\n%{http_code}' -H 'Content-Type: application/json' -X POST \
  -d '{"Image":"alpine:latest","Cmd":["echo","hello from the Docker API"],"Labels":{"lab":"yja"}}' \
  "http://localhost/v$V/containers/create?name=yja-api-demo")
rec docker_create "$(echo "$create" | tail -1)"
CID=$(echo "$create" | head -1 | jq -r .Id)
rec docker_start "$(sock -o /dev/null -w '%{http_code}' -X POST "http://localhost/v$V/containers/$CID/start")"
rec docker_wait "$(sock -X POST "http://localhost/v$V/containers/$CID/wait" | jq -c .StatusCode)"
rec docker_cli_sees_it "$(dk ps -a --filter name=^yja-api-demo$ --format '{{.Names}} {{.Image}} {{.Status}}' | cut -d' ' -f1-3)"
rec docker_cli_logs "$(dk logs yja-api-demo)"
rec docker_inspect_label "$(sock "http://localhost/v$V/containers/yja-api-demo/json" | jq -r '.Config.Labels.lab')"
rec docker_delete "$(sock -o /dev/null -w '%{http_code}' -X DELETE "http://localhost/v$V/containers/yja-api-demo")"
del2=$(sock -w '\n%{http_code}' -X DELETE "http://localhost/v$V/containers/yja-api-demo")
rec docker_delete_again "$(echo "$del2" | tail -1)"
echo "   message: $(echo "$del2" | head -1 | jq -r .message)"
rec docker_bad_version "$(sock -o /dev/null -w '%{http_code}' http://localhost/v1.0/version)"

step "8. What kubectl would send for each manifest"
py - "$F" <<'EOF' | tee -a "$OUT"
import sys, yaml
F = sys.argv[1]
CLUSTER_SCOPED = {"Namespace", "Node", "PersistentVolume", "ClusterRole"}
def path(o):
    group_version = o["apiVersion"]
    prefix = "/api/v1" if group_version == "v1" else "/apis/" + group_version
    plural = o["kind"].lower() + "s"          # good enough for these kinds; kubectl asks API discovery
    if o["kind"] in CLUSTER_SCOPED:
        return "POST %s/%s" % (prefix, plural)
    ns = o["metadata"].get("namespace", "default")
    return "POST %s/namespaces/%s/%s" % (prefix, ns, plural)
docs = [yaml.safe_load(open(F + "/pod.yaml")), yaml.safe_load(open(F + "/deployment.yaml"))]
docs += list(yaml.safe_load_all(open(F + "/multi.yaml")))
for d in docs:
    print("k8s_%s_%s=%s" % (d["kind"].lower(), d["metadata"]["name"].replace("-", "_"), path(d)))
EOF

echo
echo "The toy API is still running on $API so you can experiment. ./cleanup.sh stops it."
echo "Results saved to $OUT. Run ./verify.sh next."
