# Lab 02.01: Containers & Docker from Zero

**Needs:** Docker only. On Linux use Docker Engine (your user must be able to reach the daemon, e.g. be in the `docker` group). On Mac/Windows use Docker Desktop. Free; runs locally.

**Creates only:** containers `hello` and `web`, and images `hello-world` and `nginx:alpine` (pulled from Docker Hub).
**Never runs** `docker system prune`. `cleanup.sh` removes exactly what the lab created, by name.

```bash
./lab.sh                     # the 8 steps from the video
./verify.sh                  # 8 PASS/FAIL checks
./cleanup.sh                 # remove the lab's containers and images
HOST_PORT=8081 ./lab.sh      # if port 8080 is already in use (then also: HOST_PORT=8081 ./verify.sh)
```

| Step | Command | What you should see |
|---|---|---|
| 1 | `docker version` | Both a Client and a Server version. No Server means the daemon isn't running or you lack permission. |
| 2 | `docker run --name hello hello-world` then `docker ps -a` | The 4-step explanation, then `hello` with status `Exited (0)` |
| 3 | `docker run -d --name web -p 8080:80 nginx:alpine` | A container ID |
| 4 | `curl localhost:8080` | `<title>Welcome to nginx!</title>` |
| 5 | `docker logs web` | Access-log lines for your requests |
| 6 | `docker exec web ps` / `hostname` / write `index.html` | nginx master as PID 1; a hostname different from your machine's; your custom page |
| 7 | `docker rm -f web` then run it again | The default page again: the custom file was in the removed container's writable layer |
| 8 | `docker system df` | Disk used by images/containers/volumes/cache |

## Troubleshooting
- `permission denied while trying to connect to the docker API`: add your user to the `docker` group (Linux), then log in again.
- `port is already allocated`: another program uses the host port. Run with `HOST_PORT=8081`.

## Tested
2026-11-27 on Ubuntu 24.04.5, Docker Engine 29.10.1 (cgroup v2), with `HOST_PORT=8081` because 8080 was taken on the test machine. `verify.sh`: 8 passed, 0 failed. Running `lab.sh` twice works, and `cleanup.sh` removed only the lab's containers and images.
