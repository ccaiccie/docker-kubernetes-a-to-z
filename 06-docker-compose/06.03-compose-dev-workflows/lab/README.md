# Lab 06.03: Compose development workflows

One application, three ways of running it: the base `compose.yaml`, development settings merged automatically from `compose.override.yaml`, and production settings merged explicitly from `compose.prod.yaml`. It also uses profiles for optional services and `docker compose watch` to sync files and rebuild code as you edit.

## What it needs

- Linux with Docker and the Compose plugin (`docker compose version`), plus `curl`, `jq` and `bc`.
- Images: `nginx:alpine`, `golang:alpine`, `alpine:latest` (pulled if missing, removed by cleanup only if the lab pulled them). The lab builds `dw-web` and `dw-api` (and `:prod` tags of both).
- Ports 8160 and 8161 free on 127.0.0.1.

## Run it

```bash
./lab.sh       # ~1 min the first time (builds), then ~30 s
./verify.sh    # 27 checks against results.txt
./cleanup.sh   # removes projects dw and dw-prod and every image they built
```

The lab edits `app/web/site/index.html`, `app/web/site/NOTES.md` and `app/api/main.go` while watch is running, and puts them back afterwards.

## Files

- `app/compose.yaml`: project `dw`. Services `web` (nginx + static site, watch `sync`) and `api` (Go, watch `rebuild`), plus `debug` (profile `debug`) and `smoke` (profile `test`)
- `app/compose.override.yaml`: development: publish 127.0.0.1:8160, `LOG_LEVEL: debug`
- `app/compose.prod.yaml`: production: publish 127.0.0.1:8161, `restart: always`, read-only api, `:prod` image tags
- `app/web/`: nginx config, Dockerfile and the site; `*.md` files are ignored by watch
- `app/api/`: a Go API that reports its version and log level

## What I measured (3 runs, identical apart from timings)

| Step | Result |
|---|---|
| 1. merging | default: port 8160, LOG_LEVEL debug. `-f compose.yaml` only: 0 published ports, LOG_LEVEL info. `-f compose.yaml -f compose.prod.yaml`: port 8161, restart always, read_only true, LOG_LEVEL info |
| 2. profiles | default services `api,web`; `--profile debug` adds `debug`. up starts `api,web` (22 s first build, 2 s cached). `--profile test run --rm smoke` prints `smoke test passed`; afterwards still `api,web` |
| 3. watch | sync: the edited page is live in 0.7 s, web not recreated. Ignored NOTES.md not synced. Rebuild: api v2 live in 25.8 s with nothing cached, 2.2–2.5 s with BuildKit's cache; api recreated, web not. `--prune=false` kept the old image |
| 4. prod side by side | project `dw-prod`: `api v1, log level info`, read-only root filesystem, restart always. Project `dw` at the same time: `api v2, log level debug` |
| 5. down | 0 containers |

## Note on pruning

`docker compose watch` prunes dangling images after a rebuild by default (`--prune` defaults to true). The lab uses `--prune=false`, and `cleanup.sh` removes only untagged images that carry this lab's Compose project label.

## Experiment

- Change `sync` to `sync+restart` for web and compare the timing and container IDs.
- Run `COMPOSE_PROFILES=debug docker compose up -d` and `docker compose exec debug nslookup api`.
- Add a `compose.ci.yaml` that only runs the smoke test.
