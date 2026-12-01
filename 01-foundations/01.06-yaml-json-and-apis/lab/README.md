# Lab 01.06: YAML, JSON and APIs

You will:

- break JSON on purpose and read the errors
- prove that a YAML file and a JSON file hold identical data
- trip over the YAML type gotchas (`NO`, `on`, `1.10`, `01234`)
- drive a small REST API shaped like the Kubernetes API with curl
- create, run and delete a container by calling the Docker Engine API directly

## What it needs

- Linux with Docker. The lab uses the `alpine:latest` image. If you don't have it, `lab.sh` pulls it (about 4 MB) and `cleanup.sh` removes it again.
- `jq`, `curl` and Python 3 with PyYAML. On Ubuntu: `sudo apt install jq curl python3-yaml`.
- Port 8097 free on 127.0.0.1 for the toy API. Set `YJA_PORT` to use another port.

## Run it

```bash
./lab.sh       # runs all 8 steps and writes results.txt
./verify.sh    # 23 checks against results.txt
./cleanup.sh   # stops the toy API, removes the lab container
```

The toy API keeps running after `lab.sh` so you can experiment with it. Try these:

```bash
curl -s http://127.0.0.1:8097/apis/demo/v1/widgets | jq .
curl -s -H 'Accept: application/yaml' http://127.0.0.1:8097/apis/demo/v1/widgets/red
curl -i -X PATCH -H 'Content-Type: application/merge-patch+json' \
  -d '{"spec":{"size":42}}' http://127.0.0.1:8097/apis/demo/v1/widgets/red
```

## The steps

| Step | What happens | What I measured |
|---|---|---|
| 1. JSON | jq parses `pod.json`, then three broken files | trailing comma, `//` comment and single quotes each fail with exit code 5. A duplicate key keeps the last value (3) in jq and in Python |
| 2. YAML = JSON | Python loads `pod.yaml` and `pod.json` | identical data. The JSON file also loads unchanged with a YAML parser. 16 lines of YAML vs 18 of JSON |
| 3. Type gotchas | PyYAML (a YAML 1.1 parser) loads `gotchas.yaml` | `NO` → false, `on` and `yes` → true, `1.10` → 1.1, `01234` → 668 (octal). Every quoted value stays a string |
| 4. Indentation | a tab, then two missing spaces | the tab is a parse error. With two spaces missing, `image` silently moves out of the container and into `spec` |
| 5. More YAML | `---` documents, `|` and `>` block scalars, anchors | 3 documents. `|` keeps newlines, `>` folds them into spaces, `|-` drops the final newline. `*defaults` copies the anchored map |
| 6. REST API | curl against `api/toy_api.py` | 201 + Location, 409 AlreadyExists, 415, 400, 422, 404, 405. POST twice makes 2 objects, PUT twice leaves the same version, an old resourceVersion gets 409 Conflict, merge patch `null` deletes a field, a failed JSON-patch `test` gets 422, the second DELETE gets 404 |
| 7. Docker API | curl over `/var/run/docker.sock` | API version 1.57 (the same as `docker version`). create 201, start 204, wait `0`, `docker logs` shows the output, delete 204, delete again 404 `No such container`, `/v1.0/` gets 400 |
| 8. kubectl preview | maps each manifest to the request kubectl would send | `v1 Pod` → `POST /api/v1/namespaces/default/pods`. `apps/v1 Deployment` → `POST /apis/apps/v1/namespaces/default/deployments`. `Namespace` is cluster-scoped → `POST /api/v1/namespaces` |

## Safety

- The toy API listens on 127.0.0.1 only and keeps its data in memory.
- Access to `/var/run/docker.sock` is equivalent to root on the host. Docker's security docs say only trusted users should control the daemon. Never expose that socket over the network or mount it into containers you don't trust.
- The only container the lab creates is `yja-api-demo`, and the lab deletes it itself. Nothing is pruned.

## Files

- `files/`: the JSON and YAML examples
- `api/toy_api.py`: the toy API (Python standard library plus PyYAML)
- `lab.sh`, `verify.sh`, `cleanup.sh`
