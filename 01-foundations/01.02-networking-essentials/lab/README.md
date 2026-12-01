# Lab 01.02: Networking Essentials (a two-container network)

**Needs:** Docker and the small `alpine` image. Free; runs locally.
**Creates only:** network `nx-net` (10.89.0.0/24) and container `nx-server`. The client container uses `--rm`. **Never prunes.**

```bash
./lab.sh                       # 8 steps
./verify.sh                    # 10 PASS/FAIL checks (run before cleanup)
./cleanup.sh
SUBNET=10.89.0.0/26 ./lab.sh   # experiment: predict the broadcast address first
```

`nx-server` runs **no web server software**. `server.sh` uses `nc` to print hand-written HTTP responses (8080 → `200 OK`, 8081 → `404 Not Found`) and answers raw TCP on 9000.

| Step | What you see (test machine) |
|---|---|
| 1 | `subnet=10.89.0.0/24 gateway=10.89.0.1` |
| 3 | client `inet 10.89.0.3/24 brd 10.89.0.255`; routes `default via 10.89.0.1` and `10.89.0.0/24 dev eth0`; ipcalc /24 → broadcast .255, /26 → network 192.168.1.0, broadcast 192.168.1.63, mask 255.255.255.192 |
| 4 | `nameserver 127.0.0.11`; `nx-server` → `10.89.0.2` |
| 5 | 2/2 ping replies |
| 6 | `pong-from-tcp` on 9000; 9999 refused (exit 1) |
| 7 | `HTTP/1.1 200 OK` + headers + `hello`; `HTTP/1.1 404 Not Found` (wget exits 1) |
| 8 | LISTEN on 8080, 8081, 9000 (+ Docker DNS on 127.0.0.11) |

Note: the lab prints only the `nameserver` line of `/etc/resolv.conf`, because the other lines can contain your host's private DNS search domain.

## Tested
2026-11-27 on Ubuntu 24.04.5, Docker Engine 29.10.1, alpine 3.22.0: 10 passed, 0 failed. Cleanup left no `nx-*` containers or networks, and the host's other networks were untouched.
