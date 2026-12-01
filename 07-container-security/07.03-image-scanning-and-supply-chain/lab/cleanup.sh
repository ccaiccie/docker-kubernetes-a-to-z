#!/usr/bin/env bash
# Removes the registry (sc-registry), the internal network (sc-net), the BuildKit builder
# (sc-builder), the lab's images (label course.lab=sc), work/ (scans, SBOM, keys) and the
# Trivy cache volume (sc-trivy-cache). Tool and base images are removed only if lab.sh
# pulled them (lab.sh calls this with --keep-base, which also keeps the Trivy cache).
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
dk buildx rm sc-builder >/dev/null 2>&1 && echo "removed builder sc-builder"
for c in $(dk ps -a --format "{{.Names}}" | grep "^sc-"); do dk rm -f -v "$c" >/dev/null && echo "removed container $c"; done
dk volume rm sc-registry-data >/dev/null 2>&1 && echo "removed volume sc-registry-data"
dk network rm sc-net >/dev/null 2>&1 && echo "removed network sc-net"
ids=$(dk images -a --filter label=course.lab=sc -q | sort -u)
[ -n "$ids" ] && dk rmi -f $ids >/dev/null && echo "removed $(echo "$ids" | wc -l) lab images"
for r in $(dk images --format '{{.Repository}}:{{.Tag}}' | grep '^localhost:5002/sc/'); do dk rmi "$r" >/dev/null 2>&1; done
rm -rf work leak/token.txt results.txt
sed -i 's/version two/version one/' app/main.go
if [ "${1:-}" != "--keep-base" ]; then
  dk volume rm sc-trivy-cache >/dev/null 2>&1 && echo "removed volume sc-trivy-cache"
  for m in .pulled-*; do [ -f "$m" ] || continue
    img=$(echo "${m#.pulled-}" | sed -e 's/^aquasec_/aquasec\//' -e 's/^ghcr.io_sigstore_cosign_cosign_/ghcr.io\/sigstore\/cosign\/cosign:/' \
      -e 's/^docker_buildkit-syft-scanner_/docker\/buildkit-syft-scanner:/' -e 's/^gcr.io_distroless_static-debian13_/gcr.io\/distroless\/static-debian13:/' \
      -e 's/^moby_buildkit_/moby\/buildkit:/' -e 's/^aquasec\/trivy_/aquasec\/trivy:/' -e 's/^\([a-z0-9.-]*\)_/\1:/')
    dk rmi "$img" >/dev/null 2>&1 && echo "removed $img"; rm -f "$m"; done
fi
echo "cleanup done"
