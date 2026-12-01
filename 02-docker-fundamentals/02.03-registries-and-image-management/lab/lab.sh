#!/usr/bin/env bash
# Lesson 02.03 lab: pull, inspect, history, digest pull, platforms, local registry, push/pull, save/load.
# Creates: container rg-registry; tags localhost:$REG_PORT/lab/busybox:v1; file busybox.tar.
# Pulls busybox:$BB_TAG and registry:3 only if missing (remembered in .pulled-images).
set -uo pipefail
cd "$(dirname "$0")"
BB_TAG="${BB_TAG:-1.37}"; REG_PORT="${REG_PORT:-5001}"; IMG="busybox:$BB_TAG"; LOCAL="localhost:$REG_PORT/lab/busybox:v1"
step() { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }
: > results.txt; touch .pulled-images
for i in "$IMG" registry:3; do docker image inspect "$i" >/dev/null 2>&1 || echo "$i" >> .pulled-images; done
docker rm -f rg-registry >/dev/null 2>&1 || true

step "1. Pull $IMG (watch for the Digest line)"
docker pull "$IMG" | tail -n 3

step "2. List with --digests and read key fields with inspect"
docker image ls --digests busybox
docker image inspect "$IMG" --format 'RepoTags={{.RepoTags}}
RepoDigests={{.RepoDigests}}
Architecture={{.Architecture}}  Os={{.Os}}  Size={{.Size}} bytes  Layers={{len .RootFS.Layers}}'
DIGEST=$(docker image inspect "$IMG" --format '{{index .RepoDigests 0}}' | cut -d@ -f2)
echo "digest=$DIGEST" >> results.txt
echo "arch=$(docker image inspect "$IMG" --format '{{.Architecture}}')" >> results.txt
echo "image_id=$(docker image inspect "$IMG" --format '{{.Id}}')" >> results.txt

step "3. History: which instruction created each layer"
docker image history "$IMG"

step "4. Pull again BY DIGEST: nothing is downloaded"
out=$(docker pull "busybox@$DIGEST" 2>&1); echo "$out" | tail -n 3
echo "$out" | grep -q "Pull complete" && echo "digest_pull_downloaded=yes" >> results.txt || echo "digest_pull_downloaded=no" >> results.txt

step "5. Which platforms does $IMG support? (manifest list)"
docker buildx imagetools inspect "$IMG" | grep -E "^Name|MediaType|Platform:" | head -n 14
echo "platforms=$(docker buildx imagetools inspect "$IMG" | grep -c 'Platform:')" >> results.txt

step "6. Start our own registry: registry:3 on localhost:$REG_PORT"
docker run -d --name rg-registry -p "$REG_PORT:5000" registry:3 >/dev/null
for i in $(seq 20); do curl -sf "http://localhost:$REG_PORT/v2/" >/dev/null && break; sleep 0.5; done
echo "registry API: $(curl -s -o /dev/null -w '%{http_code}' http://localhost:$REG_PORT/v2/)"

step "7. Tag for localhost and push (no login needed for this local test registry)"
docker tag "$IMG" "$LOCAL"
docker push "$LOCAL" | tail -n 2
echo "catalog:   $(curl -s http://localhost:$REG_PORT/v2/_catalog)"
echo "tags/list: $(curl -s http://localhost:$REG_PORT/v2/lab/busybox/tags/list)"
echo "catalog=$(curl -s http://localhost:$REG_PORT/v2/_catalog | tr -d ' ')" >> results.txt

step "8. Remove the local tag, pull it back from OUR registry; then copy the original index"
docker rmi "$LOCAL" >/dev/null
docker pull "$LOCAL" | tail -n 2
LD=$(docker image inspect "$LOCAL" --format '{{range .RepoDigests}}{{.}} {{end}}' | tr ' ' '\n' | grep "^localhost:$REG_PORT" | cut -d@ -f2)
echo "Docker Hub digest (multi-platform index): $DIGEST"
echo "our registry digest (single-platform)   : $LD   <- a NEW manifest, so a new digest"
echo "image ID Hub copy : $(docker image inspect "$IMG" --format '{{.Id}}')"
echo "image ID ours     : $(docker image inspect "$LOCAL" --format '{{.Id}}')   <- same content"
echo "local_registry_digest=$LD" >> results.txt
echo "local_image_id=$(docker image inspect "$LOCAL" --format '{{.Id}}')" >> results.txt
docker buildx imagetools create -t "localhost:$REG_PORT/lab/busybox:copy" "$IMG" >/dev/null 2>&1
CD=$(curl -s -I -H 'Accept: application/vnd.oci.image.index.v1+json' "http://localhost:$REG_PORT/v2/lab/busybox/manifests/copy" | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}' | tr -d '\r')
echo "copied with buildx imagetools create    : $CD   <- original manifests copied, digest preserved"
echo "copy_digest=$CD" >> results.txt

step "9. save -> rmi -> load: the same image ID returns"
docker save -o busybox.tar "$IMG"; ls -lh busybox.tar | awk '{print "busybox.tar " $5}'
docker rmi "$IMG" >/dev/null 2>&1 || true
docker load -i busybox.tar | tail -n 1
echo "image_id_after_load=$(docker image inspect "$IMG" --format '{{.Id}}')" >> results.txt
echo; echo "Results in results.txt.  Next: ./verify.sh   then   ./cleanup.sh"
