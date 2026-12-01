# Lab 06.02: Multi-service applications

A four-service application in one Compose project: nginx (`web`), a Go API (`api`), PostgreSQL (`db`) and Redis (`cache`). It uses health checks, `depends_on` conditions, `.env` interpolation, an `env_file`, two networks (one internal) and a file-based secret.

## What it needs

- Linux with Docker and the Compose plugin (`docker compose version`), plus `curl`, `jq` and `bc`.
- Images: `nginx:alpine`, `golang:alpine`, `alpine:latest`, `postgres:15-alpine`, `redis:alpine` (pulled if missing, and removed by cleanup only if the lab pulled them). The lab builds `ms-api`; the build downloads one Go module, `github.com/lib/pq`.
- Port 8150 free on 127.0.0.1.

## Run it

```bash
./lab.sh       # first run ~1.5 min (build + database init), then ~1 min
./verify.sh    # 36 checks against results.txt
./cleanup.sh   # removes projects ms and ms-race, the ms-api image and the generated password
```

## Files

- `app/compose.yaml`: project `ms`. Services `web`, `api`, `db`, `cache`; networks `front` and `back` (internal); volume `db-data`; secret `db_password`
- `app/compose.race.yaml`: project `ms-race`, the same api and db with the short `depends_on` form, to show the startup race
- `app/.env`: `WEB_PORT` and `POSTGRES_TAG`, used by Compose for `${...}` interpolation
- `app/api.env`: settings passed into the api container with `env_file:`
- `app/nginx.conf`: proxies to `api:8080`
- `app/api/`: the Go API. Postgres is the source of truth; Redis is a cache (cache-aside). `/healthz` checks only the database
- `app/secrets/db_password.txt`: created by lab.sh with a random lab-only value (git-ignored)

## What I measured (3 runs, identical apart from timings)

| Step | Result |
|---|---|
| 1. config | port 8150 and postgres:15-alpine from `.env`; `DB_HOST=db` from `api.env`; `WEB_PORT=9999` in the shell beats `.env` |
| 2. up --wait | 38 s first run (build), 14 s cached. db, cache and api all healthy. api started 5.8 s after db, web 5.4 s after api |
| 3. race | short `depends_on`: api exited 1, `connection refused`; the database was ready seconds later |
| 4. networks | web resolves api but not db; api resolves db and cache; db has no default route; only web publishes a port |
| 5. cache | request 1: visits=1 (cache miss); request 5: visits=5 (cache hit); db rows 5, Redis value 5; after restarting Redis: visits=6 (cache miss) |
| 6. failures | cache stopped: HTTP 200, "(cache down)", api healthy. db stopped: HTTP 503, api unhealthy after 5–6 s, restart count 0; healthy again within 1 s of db starting; no rows lost |
| 7. secret | the password appears 0 times in `docker inspect` of db and api; it is the file `/run/secrets/db_password` |
| 8. down -v | 0 containers, 0 volumes |

## Experiment

- Change `depends_on` for api back to the short form in `compose.yaml` and run `docker compose up -d` a few times on a fresh volume.
- Add `restart: on-failure` to the race file and watch the api succeed on a later attempt.
- Put `db` on the `front` network and repeat step 4.
