# Lab 04.04: A reverse proxy in front of containers

One front door for many containers. First NGINX with a hand-written config (routing by host name, TLS, redirects, static and dynamic upstreams), then Traefik discovering containers from Docker labels.

## What it needs

- Linux with Docker, `openssl` and `curl`.
- `nginx:alpine` and `traefik:v3` (about 225 MB). Either is pulled if missing, and `cleanup.sh` removes it again.
- Ports 8180, 8443 and 8280 free on 127.0.0.1.

## Safety

- Published ports are on 127.0.0.1 only. The backends publish nothing.
- The certificate is self-signed for `*.localhost` names and valid for 7 days. curl trusts it with `--cacert`, so nothing is installed in your system trust store.
- Traefik mounts the Docker socket **read-only**. Even read-only socket access is powerful, and Traefik's own docs warn that "If Traefik is attacked, then the attacker might get access to the underlying host." Fine for a lab. In production, use a socket proxy or another provider.

## Run it

```bash
./lab.sh       # about 1 minute
./verify.sh    # 18 checks against results.txt
./cleanup.sh   # removes rp-* containers, the rp-net network and the certs
```

## What I measured (3 runs)

| Step | Result |
|---|---|
| 1. Backends | 3 nginx backends on `rp-net`, 0 published ports |
| 2. NGINX | `http://…:8180/cart` → `301 https://shop.localhost:8443/cart`. TLS verifies (0). The backend sees `host=shop.localhost proto=https` and an X-Forwarded-For. blog.localhost → rp-blog-1. An unknown host → 404. 10 requests: shop-1 5, shop-2 5 |
| 3. Scale up | after adding rp-shop-3: static upstream 6/6/0, dynamic (`resolve`) upstream 4/4/4. After `nginx -s reload` the static one is 4/4/4 too |
| 4. A replica dies | static: 12/12 still 200 (proxy_next_upstream), with "upstream timed out (110: Operation timed out)" and "upstream server temporarily disabled" in the log. Dynamic: the stopped replica disappears |
| 5. Traefik v3.8.0 | two labeled containers 5/5. A third appears in 1.3–1.6 s and gets 4/4/4. A stopped one disappears. An unlabeled host → 404 |
