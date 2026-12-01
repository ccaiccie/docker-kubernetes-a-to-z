# Lab 01.03: TLS & Certificates (be your own CA, break TLS on purpose)

**Needs:** `openssl` and `curl` (preinstalled on most Linux; on macOS the system ships LibreSSL, so use `brew install openssl` if commands differ). Runs on your host but **only listens on 127.0.0.1** (ports 8443, 8444). All files go in `./certs`, and `cleanup.sh` deletes them, **including every private key**.

```bash
./lab.sh       # 8 steps; servers are stopped at the end
./verify.sh    # 10 PASS/FAIL checks (run before cleanup)
./cleanup.sh
```

| Step | What happens | Result on the test machine (OpenSSL 3.0.13, curl 8.5.0) |
|---|---|---|
| 1 | private root CA | `CA:TRUE` (critical) |
| 2 | key + CSR + CA-signed cert for `app.example.test` | 30-day validity, SAN `DNS:app.example.test`, `CA:FALSE` |
| 3 | `x509 -text` fields, `openssl verify` | `app.crt: OK` |
| 4 | `openssl s_server` on 127.0.0.1:8443 | |
| 5 | curl without CA / with `--cacert` / wrong name | exit 60 "unable to get local issuer certificate" / HTTP 200 / exit 60 "no alternative certificate subject name matches" |
| 6 | `curl -k` with the wrong name | HTTP 200: why `-k` is dangerous |
| 7 | `s_client` | `New, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384`, verify 0 (ok); `-tls1_1` → "no protocols available" |
| 8 | mTLS on :8444 without/with client cert | exit 56 "tlsv13 alert certificate required" / HTTP 200 |

`.test` is a reserved top-level domain (RFC 6761), so these names never collide with real sites. `--resolve` points them at 127.0.0.1 without editing `/etc/hosts`.

## Tested
2026-11-27 on Ubuntu 24.04.5: 10 passed, 0 failed. After cleanup, no listeners were left on 8443/8444 and `certs/` was deleted.
