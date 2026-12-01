# Lab 11.05: Ingress TLS and Annotations

HTTPS on Ingress with cert-manager v1.21.3 and Traefik 3.8, behind MetalLB, on a two-node kind cluster. The lab covers:
- a private CA built from cert-manager issuers
- a certificate created from an Ingress's tls section
- what Traefik needs before it serves HTTPS
- verified HTTPS, and the default certificate for unknown names
- a Traefik annotation, and an annotation meant for another controller
- re-issuing a certificate

## What it needs

- Linux with Docker, plus `jq`, `curl` and `openssl`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/). I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `traefik:v3`, `quay.io/jetstack/cert-manager-{controller,cainjector,webhook}:v1.21.3`, MetalLB v0.16.2 and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- `k8s/cert-manager-v1.21.3.yaml` is the unmodified release manifest.
- No host ports are published. Every key and certificate lives in the cluster or in `work/`, and is deleted with them.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 5 minutes
./verify.sh    # 24 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## What I measured (3 runs, 24/24 each)

| Step | Result |
|---|---|
| 1. issuers | `selfsigned` → `lab-ca` Certificate (CN techtohire lab CA) → `lab-ca` ClusterIssuer, all Ready |
| 2. certificate | `cert-manager.io/cluster-issuer: lab-ca` on Ingress `secure`: Certificate `secure-tls` Ready in about 2 s, owned by the Ingress, SAN `secure.example.test`, 90 days, renewal at day 60 |
| 2b. serving | tls section only: HTTPS 404, HTTP reached web-a. Adding `traefik.ingress.kubernetes.io/router.tls: "true"`: HTTPS verified against the lab CA; without the CA curl exits 60; HTTP now 404. Unknown SNI: `CN = TRAEFIK DEFAULT CERT` |
| 3. Traefik annotations | `router.entrypoints: websecure` + `router.tls`: HTTPS ok, HTTP 404 |
| 4. foreign annotation | `nginx.ingress.kubernetes.io/rewrite-target: /` ignored: `/app/x` arrived unchanged |
| 5. re-issue | deleting the Secret produced a new serial; Traefik served it without a restart |
