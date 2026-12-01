#!/usr/bin/env bash
# Deletes the kind cluster "cap1" (and MetalLB with it) and work/. Removes the "kind" Docker network
# only if the lab created it and nothing else uses it. Base images are removed only if lab.sh pulled them (lab.sh
# calls this with --keep-base before it starts).
cd "$(dirname "$0")"
if docker info >/dev/null 2>&1; then DIRECT=1; else DIRECT=0; fi
dk() { if [ "$DIRECT" = 1 ]; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
kd() { if [ "$DIRECT" = 1 ]; then kind "$@"; else sg docker -c "kind $(printf '%q ' "$@")"; fi; }
for c in cap1; do
  if kd get clusters 2>/dev/null | grep -qx "$c"; then kd delete cluster --name "$c" --kubeconfig "$PWD/work/kubeconfig" >/dev/null 2>&1 && echo "deleted kind cluster $c"; fi
done
if [ -f .created-kind-network ] && [ -z "$(dk network inspect kind -f '{{range .Containers}}x{{end}}' 2>/dev/null)" ]; then
  dk network rm kind >/dev/null 2>&1 && echo "removed network kind"; rm -f .created-kind-network; fi
if [ "${1:-}" != "--keep-base" ]; then
  for m in .pulled-*; do [ -f "$m" ] || continue
    case $m in .pulled-nginx_alpine) dk rmi nginx:alpine;;
               .pulled-postgres_15-alpine) dk rmi postgres:15-alpine;;
               .pulled-alpine_latest) dk rmi alpine:latest;;
               .pulled-kindest_node_v1.37.0) dk rmi kindest/node:v1.37.0;;
               .pulled-quay.io_metallb_controller_v0.16.2) dk rmi quay.io/metallb/controller:v0.16.2;;
               .pulled-quay.io_metallb_speaker_v0.16.2) dk rmi quay.io/metallb/speaker:v0.16.2;;
               .pulled-traefik_v3) dk rmi traefik:v3;; esac >/dev/null 2>&1; rm -f "$m"; done
fi
rm -rf work results.txt
echo "cleanup done"
