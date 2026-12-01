# Lab 04.03: Port publishing, iptables and firewalls

What really happens when you publish a port: NAT rules, the chain order that lets published ports bypass ufw, docker-proxy, and how rules come and go with containers.

## What it needs

- Linux with Docker using the default iptables firewall backend (`docker info` → "Firewall Backend: iptables").
- `alpine:latest` and `nginx:alpine`. The lab also builds a tiny image, `pp-fwtools:1` (alpine + the iptables package, a ~1–2 MB download from the Alpine mirror), to **read** the host's rules.
- Ports 8110–8111 free on 127.0.0.1 (set `PP_PORT` to move them).

## Safety

- Every port is published on **127.0.0.1 only**.
- The tools container runs `--privileged --network host` so it can **list** the host's firewall rules. It never adds, changes or deletes a rule, and the lab reports only rules that belong to its own container.

## Run it

```bash
./lab.sh       # about 30 seconds
./verify.sh    # 18 checks against results.txt
./cleanup.sh   # removes pp-* containers, the pp-other network and pp-fwtools:1
```

## What I measured (3 runs, identical)

| Step | Result |
|---|---|
| 1. Publish forms | `80/tcp -> 127.0.0.1:8110`, `80/tcp -> 127.0.0.1:<random ephemeral>`, `80/udp -> 127.0.0.1:8111`. Both TCP ports answer 200. `ss` shows `127.0.0.1:8110` only |
| 2. NAT | 3 DNAT rules, e.g. `-d 127.0.0.1/32 ! -i docker0 -p tcp --dport 8110 -j DNAT --to-destination 172.17.0.3:80`. 2 filter ACCEPT rules (tcp + udp). nat PREROUTING jumps to DOCKER |
| 3. Chains | FORWARD jumps to `DOCKER-USER` before `DOCKER-FORWARD`. DOCKER-USER exists for your own rules. FORWARD policy on my host: ACCEPT (Docker sets DROP only when it enables IP forwarding itself) |
| 4. docker-proxy | one `docker-proxy -proto tcp -host-ip 127.0.0.1 -host-port 8110` process. nginx logs the client as 172.17.0.1 (the bridge gateway) |
| 5. Other networks | a container on another network times out reaching port 80. A container on the same network gets the page without any publishing |
| 6. Conflicts | publishing 127.0.0.1:8110 twice → `port is already allocated` |
| 7. Stop | the DNAT rules and docker-proxy disappear when the container stops |
