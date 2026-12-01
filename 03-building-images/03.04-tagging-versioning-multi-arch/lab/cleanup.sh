#!/usr/bin/env bash
# Removes the lab's registry (and its volume), the tvm-builder BuildKit container,
# and every tvm image. Base images are removed only if lab.sh pulled them
# (lab.sh itself calls this with --keep-base before it starts). Nothing is pruned.
cd "$(dirname "$0")"
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
dk buildx rm tvm-builder >/dev/null 2>&1 && echo "removed builder tvm-builder"
for c in $(dk ps -a --format '{{.Names}}' | grep '^tvm-'); do dk rm -f "$c" >/dev/null && echo "removed container $c"; done
dk volume rm tvm-registry-data >/dev/null 2>&1 && echo "removed volume tvm-registry-data"
ids=$(dk images --format '{{.ID}} {{.Repository}}' | awk '$2 ~ /^(tvm-version|localhost:[0-9]+\/tvm\/)/{print $1}' | sort -u)
[ -n "$ids" ] && dk rmi -f $ids >/dev/null && echo "removed $(echo "$ids" | wc -l) images"
# Images whose tag moved to a newer build are left untagged; every lab build carries this label.
ids=$(dk images -a --filter label=course.lab=tvm -q | sort -u)
[ -n "$ids" ] && dk rmi -f $ids >/dev/null && echo "removed $(echo "$ids" | wc -l) untagged lab images"
[ "${1:-}" = "--keep-base" ] || for m in .pulled-*; do [ -f "$m" ] || continue
  case $m in .pulled-golang_alpine) dk rmi golang:alpine;; .pulled-registry_3) dk rmi registry:3;;
             .pulled-moby_buildkit_buildx-stable-1) dk rmi moby/buildkit:buildx-stable-1;;
             .pulled-gcr.io_distroless_static-debian13_nonroot) dk rmi gcr.io/distroless/static-debian13:nonroot;; esac
  rm -f "$m"; done
rm -rf results.txt logs
echo "cleanup done"
