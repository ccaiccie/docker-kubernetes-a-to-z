# Lab 11.08: Exposing TCP, UDP and gRPC

Gateway API v1.7.0 beyond HTTP, on a two-node kind cluster, with Traefik 3.8 behind MetalLB (entry points web :8000, websecure :8443, tcp :9000, udp :9001). The lab covers:
- one Gateway with HTTP, TLS-passthrough, TCP and UDP listeners
- a TCPRoute to a plain TCP echo service
- a TLSRoute passed through to a backend that terminates TLS itself
- a GRPCRoute's status
- a UDPRoute that Traefik doesn't implement

## What it needs

- Linux with Docker, plus `jq`, `curl` and `openssl`.
- [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and [kubectl](https://kubernetes.io/docs/tasks/tools/). I used kind v0.33.0 and kubectl v1.37.3.
- Images: `nginx:alpine`, `alpine:latest`, `traefik:v3` (3.8.0), MetalLB v0.16.2 and `kindest/node:v1.37.0`. The lab pulls them if they're missing, and cleanup removes them only if the lab pulled them.
- The backend certificate is a throwaway self-signed one for `pass.example.test`, created in `work/` and deleted by cleanup.
- No host ports are published. The LoadBalancer IP lives on the local kind Docker network.
- Run one kind lab at a time.

## Run it

```bash
./lab.sh       # about 4 minutes
./verify.sh    # 20 checks against results.txt
./cleanup.sh   # deletes the cluster and work/
```

## What I measured (3 runs, 20/20 each)

| Step | Result |
|---|---|
| 1. listeners | http (HTTPRoute, GRPCRoute), tls-passthrough (TLSRoute), tcp (TCPRoute) Programmed; udp had no conditions and no kinds |
| 2. TCPRoute | port 9000: `hello-gateway` → `app=tcp-echo got=hello-gateway`; Accepted |
| 3. TLSRoute | `https://pass.example.test` verified with only the backend's certificate; certificate on the gateway IP: `CN = secure-web backend`; another SNI → 404 with Traefik's default certificate |
| 4. gRPC / UDP | GRPCRoute Accepted + ResolvedRefs; UDPRoute had no status, and the udp listener showed 0 attached routes |
