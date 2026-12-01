# Lab 01.04: Load Balancing Fundamentals (measure every algorithm, kill a backend)

**Needs:** Docker only. Images: `nginx:alpine` and `alpine` (pulled only if missing). Everything runs on a private Docker network `lb-net`; no ports are published on your host.

```bash
./lab.sh       # 9 steps, results saved to results.txt
./verify.sh    # 10 PASS/FAIL checks + 1 INFO line (run before cleanup)
./cleanup.sh   # removes lb-b1 lb-b2 lb-b3 lb-proxy and lb-net only
```

| Step | What happens | Result on the test machine (8 cores) |
|---|---|---|
| 1 | round robin (no method line) | `lb-b1=4 lb-b2=4 lb-b3=4` |
| 1b | same, **without** `zone` (INFO) | `lb-b1=9 lb-b2=2 lb-b3=1`: each of the 8 workers keeps its own counter |
| 2 | `weight=4` on lb-b1 | `8 · 2 · 2` |
| 3 | `ip_hash` | `lb-b3=12` (one client → one backend) |
| 4 | `least_conn` | `4 · 4 · 4` (sequential requests tie → weighted round robin) |
| 5 | stop lb-b2 mid-traffic | `lb-b1=6 lb-b3=6`, 12/12 succeeded, log: `connect() failed (111: Connection refused)` |
| 6 | what the backend sees | `remote_addr` = proxy, `X-Forwarded-For` = client |
| 7 | L7: `location /api/` → lb-b3 only | `lb-b3=12` |
| 8 | L4 `stream` on :9000, same path | b1, b2 and b3 all answer; `x_forwarded_for=` empty |

Files: `conf/backend.conf` (each backend prints its name, path, remote_addr and X-Forwarded-For), `conf/lb-template.conf` (the L7 load balancer; `__METHOD__` is filled in by lab.sh), `conf/stream.conf` (the L4 proxy).

Your step 1b numbers depend on your CPU core count, which is why verify reports it as INFO instead of PASS/FAIL.

## Tested
2026-11-28 on Ubuntu 24.04.5 with the official nginx:alpine image: 10 passed, 0 failed on 3 runs in a row. After cleanup: 0 lb- containers, 0 lb-net networks. Cleanup removes an image only if lab.sh pulled it (marker files `.pulled-*`) and never prunes.
