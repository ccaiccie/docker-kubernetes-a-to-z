# Lab 01.05: Proxies, NAT & Firewalls (build a NAT gateway and a stateful firewall)

**Needs:** Docker only. Images: `nginx:alpine` and `alpine` (pulled only if missing), plus one image the lab **builds**: `pnf-router` (= `alpine` + the `iptables` package, see `router.Dockerfile`).

**Safe by design:** every iptables rule runs inside the router container's own network namespace (`--cap-add NET_ADMIN` applies to that container only). Your host firewall is never touched. `pnf-lan` and `pnf-wan` are `--internal` networks, so nothing reaches the real internet. The only published port is `127.0.0.1:8095`.

```bash
./lab.sh       # 8 steps, results saved to results.txt
./verify.sh    # 16 PASS/FAIL checks (run before cleanup)
./cleanup.sh   # removes 7 pnf-* containers, 3 networks and the pnf-router image
```

| Network | Subnet | Role |
|---|---|---|
| pnf-lan | 10.77.0.0/24 (RFC 1918) | private office: pnf-client .10, pnf-app .20, pnf-router .2, pnf-proxy .3 |
| pnf-wan | 203.0.113.0/24 (RFC 5737 documentation range) | pretend internet: pnf-web .80, pnf-ext .50, pnf-router .2, pnf-proxy .3 |
| pnf-pub | 10.78.0.0/24 | step 8 only (Docker port publishing) |

| Step | What happens | Result on the test machine |
|---|---|---|
| 1 | reverse proxy (pnf-proxy :80 → pnf-app) | app sees `remote_addr=10.77.0.3`, `x_forwarded_for=203.0.113.50`; direct to 10.77.0.20 → curl exit 7 |
| 2 | forward proxy (`http_proxy=http://10.77.0.3:3128`) | no proxy → exit 7; with proxy → web sees 203.0.113.3; request line `GET http://203.0.113.80/ HTTP/1.1`; 203.0.113.50 → **403** |
| 3 | default route via the router, **no NAT** | curl exit 28 (pnf-web has no route back to 10.77.0.0/24) |
| 4 | `MASQUERADE` | web sees `remote_addr=203.0.113.2`; rule counter 1 packet (only the first packet of a connection) |
| 5 | `DNAT` 203.0.113.2:8080 → 10.77.0.20:80 | app sees the real client `203.0.113.50` |
| 6 | NAT is not a firewall | after `ip route add 10.77.0.0/24 via 203.0.113.2`, pnf-ext reaches 10.77.0.20 **and** 10.77.0.10 directly |
| 7 | stateful firewall (`-P FORWARD DROP`, ESTABLISHED/RELATED, 2 allow rules) | direct → exit 28; forwarded port OK; client → web OK; client → 203.0.113.50 exit 28; 6 packets hit the DROP policy |
| 8 | `docker run -p 127.0.0.1:8095:80` | `80/tcp -> 127.0.0.1:8095`; container sees `10.78.0.1` (docker-proxy, the userland proxy for loopback) |

## Tested
2026-11-28 on Ubuntu 24.04.5 with Docker 29.10.1: 16 passed, 0 failed on 3 runs in a row. After cleanup: 0 pnf- containers, 0 pnf- networks, 0 pnf-router images. Cleanup removes a base image only if lab.sh pulled it (`.pulled-*` markers) and never prunes.
