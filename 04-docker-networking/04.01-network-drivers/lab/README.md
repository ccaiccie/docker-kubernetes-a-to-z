# Lab 04.01: Docker network drivers

Ten short experiments covering every built-in driver: none, host, the default bridge, user-defined bridges, `--internal`, macvlan, ipvlan and overlay.

## What it needs

- Linux with Docker, and the `alpine:latest` and `nginx:alpine` images. Either is pulled if missing, and `cleanup.sh` removes it again.
- No ports are published. The macvlan and ipvlan networks are created **without a parent interface**, so Docker gives each one an isolated dummy parent. Docker's ipvlan docs say this is "the exact same as the --internal option". Nothing touches your physical network, and no swarm is created.

## Run it

```bash
./lab.sh       # about 30 seconds
./verify.sh    # 27 checks against results.txt
./cleanup.sh   # removes the nd-* containers and networks
```

## What I measured (identical on 3 runs)

| Step | Result |
|---|---|
| 1. Defaults | `bridge:bridge`, `host:host`, `none:null`. docker0 is 172.17.0.1/16 |
| 2. none | only `lo`, and 0 routes |
| 3. host | same hostname and the same interfaces as the host. `-p` prints "Published ports are discarded when using host network mode" |
| 4. Default bridge | ping by IP works, ping by name gives `bad address`. resolv.conf is a copy "Based on host file" |
| 5. veth | the container's eth0 pairs with a host `veth…` interface whose master is `docker0` |
| 6. User-defined bridge | its own `br-<id>` bridge, nameserver `127.0.0.11`, names resolve, `wget http://nd-web/` returns "Welcome to nginx!" |
| 7. Isolation | a container on another network gets `bad address` by name and `timed out` by IP. After `docker network connect` it works and has eth0 + eth1 |
| 8. --internal | no default route |
| 9. macvlan / ipvlan | macvlan gives each container its own MAC, ipvlan shares one. Containers reach each other. Docker created a `dm-…` dummy parent. The host can't reach them |
| 10. overlay | "This node is not a swarm manager" |
