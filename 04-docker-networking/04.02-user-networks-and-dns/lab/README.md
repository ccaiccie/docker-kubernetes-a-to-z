# Lab 04.02: User-defined networks and DNS

How containers find each other: Docker's embedded DNS server, names, aliases, round-robin records, `--add-host` and custom DNS settings.

## What it needs

- Linux with Docker, and the `alpine:latest` and `nginx:alpine` images. Either is pulled if missing, and `cleanup.sh` removes it again.
- No ports are published. One step looks up `docker.com` to show that external names are forwarded to your host's DNS.

## Run it

```bash
./lab.sh       # about 30 seconds
./verify.sh    # 26 checks against results.txt
./cleanup.sh   # removes the dns-* containers and networks
```

Lookups use a trailing dot (`nslookup api.`). busybox's nslookup tries your host's DNS search domain first, and the dot marks the name as complete.

## What I measured (3 runs)

| Step | Result |
|---|---|
| 1. Embedded DNS | nameserver `127.0.0.11`. resolv.conf records the upstream servers in an `ExtServers` comment. External names resolve |
| 2. Names | the container name, the `--hostname`, and `name.network` all resolve. `DNSNames` = name, short ID, hostname. Reverse lookup returns `dns-web.dns-net` |
| 3. Alias | 3 containers with `--network-alias api` → 3 A records. 30 requests split unevenly, differently each run: 6/14/10, 8/10/12, 14/10/6, 5/14/11 |
| 4. Stop/start | a stopped container leaves the alias (2 records) and its name stops resolving. It comes back on start (3) |
| 5. Scope | an alias added with `docker network connect --alias` exists only on that network |
| 6. --add-host | writes `/etc/hosts` (`10.99.0.5 legacy-db`). `host-gateway` = 172.17.0.1 (docker0). Not visible in DNS to other containers |
| 7. --dns | resolv.conf still says `127.0.0.11`, with `ExtServers: [192.0.2.53]`. `--dns-search` and `--dns-opt ndots:2` are applied. Container names still resolve |
| 8. Default bridge | no embedded DNS |
