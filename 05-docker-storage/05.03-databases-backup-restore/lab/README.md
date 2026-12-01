# Lab 05.03: A database in a container, backed up and restored

PostgreSQL 15 in a container with a named volume and a health check. 10,000 rows are fingerprinted (row count + md5) and then backed up and restored three ways: by recreating the container on the same volume, with `pg_dump`/`pg_restore`, and with a file-level copy of a stopped database. Each result is checked against the fingerprint.

## What it needs

- Linux with Docker, `postgres:15-alpine` and `alpine:latest` (pulled if missing, removed by cleanup).
- No ports are published. Every client runs through `docker exec`.
- The database password is a random, lab-only value in `./work/secrets/pg-password`, passed with `POSTGRES_PASSWORD_FILE`.

## Run it

```bash
./lab.sh       # about 1 minute
./verify.sh    # 13 checks against results.txt
./cleanup.sh   # removes db-* containers, db-* volumes and ./work
```

## What I measured (3 runs)

| Step | Result |
|---|---|
| 1. Start | the image declares `VOLUME /var/lib/postgresql/data` and STOPSIGNAL SIGINT. Healthy in 3.4–3.5 s. Server 15.13 |
| 2. Data | 10,000 rows, fingerprint `10000:6db88f71…` |
| 3. Traps | without `-v` the data goes to a 64-character anonymous volume. `POSTGRES_PASSWORD` shows in `docker inspect`; `POSTGRES_PASSWORD_FILE` doesn't |
| 4. Recreate | a new container on the same volume has the identical fingerprint |
| 5. pg_dump | custom format 48 KB, plain SQL 165 KB (with `COPY public.orders`). pg_restore into a fresh database in 0.4–0.5 s gives the identical fingerprint |
| 6. Under load | 400 transactions of 100 rows each run while dumping. Each restored dump held only whole batches (17,700 / 18,900 / 18,600 rows) while the live DB had moved on: a consistent snapshot |
| 7. File copy | `docker stop` (fast shutdown) in 0.6–0.7 s, then tar of the volume: 8.6 MB. Restored into a new volume, the fingerprint is identical |
