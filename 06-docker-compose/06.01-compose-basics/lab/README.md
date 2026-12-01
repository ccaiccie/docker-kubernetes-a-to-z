# Lab 06.01: Compose basics

A two-service application in one `compose.yaml`: an nginx front door and a small Go API built from its own Dockerfile, with a named volume for a request counter.

## What it needs

- Linux with Docker and the Compose plugin (`docker compose version`).
- Images: `nginx:alpine`, `golang:alpine` and `alpine:latest` (pulled if missing, removed by cleanup). The lab builds `cb-api`.
- Port 8140 free on 127.0.0.1.

## Run it

```bash
./lab.sh       # first run ~30 s (it builds the API), then a few seconds
./verify.sh    # 21 checks against results.txt
./cleanup.sh   # docker compose down -v, then removes the cb-api image
```

## Files

- `app/compose.yaml`: the project (`name: cb`). The services are `web` and `api`, with volume `api-data`
- `app/nginx.conf`: proxies to `api:8080`, with `resolve` so scaled replicas are picked up
- `app/api/`: the Go API (standard library only) and its multi-stage Dockerfile

## What I measured (3 runs, identical)

| Step | Result |
|---|---|
| 1. config | services `api,web`, volume `api-data`, project `cb`, network `default` added automatically |
| 2. up | containers `cb-api-1,cb-web-1`, network `cb_default`, volume `cb_api-data`, image `cb-api` built. `web → api` works. `ps`: both running. `logs api` shows the requests |
| 3. DNS | `api` resolves from `web` to the api container's IP. The api publishes 0 ports |
| 4. Scale | `--scale api=3` gives 3 replicas, and 12 requests reach all 3. The counter on the shared volume keeps counting |
| 5. Change | after editing api's environment, `up -d` recreated **only** api. The new greeting is live |
| 6. down | containers 0, network 0, volume **kept**. Data survives down/up (18 → 20). `down -v` removes the volume |
