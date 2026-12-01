#!/usr/bin/env bash
# Lesson 03.04 lab: tagging, versioning and multi-architecture images.
# Runs a local registry (tvm-registry on 127.0.0.1:5001, volume tvm-registry-data),
# a BuildKit builder container (tvm-builder), and builds images named tvm-* and
# localhost:5001/tvm/*. Nothing is installed on the host and no emulators are registered.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
APP=$LAB/app
OUT=$LAB/results.txt
PORT=${TVM_PORT:-5001}
REG=localhost:$PORT
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$LAB/logs"
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
imgid() { dk image inspect "$1" --format '{{.Id}}' | cut -c8-19; }
remote_digest() { curl -s -I -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json' \
  "http://$REG/v2/$1/manifests/$2" | tr -d '\r' | awk -F': ' 'tolower($1)=="docker-content-digest"{print substr($2,8,12)}'; }

for img in golang:alpine gcr.io/distroless/static-debian13:nonroot registry:3 moby/buildkit:buildx-stable-1; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull "$img" && touch "$LAB/.pulled-$(echo "$img" | tr ':/' '__')"; fi
done

step "0. Start a local registry on 127.0.0.1:$PORT"
dk rm -f tvm-registry >/dev/null 2>&1 || true
dk run -d --name tvm-registry -p "127.0.0.1:$PORT:5000" -v tvm-registry-data:/var/lib/registry registry:3 >/dev/null
for _ in $(seq 50); do curl -s "http://$REG/v2/" >/dev/null && break; sleep 0.2; done
rec registry_api "$(curl -s -o /dev/null -w '%{http_code}' "http://$REG/v2/")"

step "1. One image, many tags"
dk build -q --label course.lab=tvm -t tvm-version:1.4.2 --build-arg VERSION=1.4.2 "$APP" > "$LAB/logs/build-142.log" 2>&1
for t in 1.4 1 latest; do dk tag tvm-version:1.4.2 "tvm-version:$t"; done
rec tags_local "$(dk images tvm-version --format '{{.Tag}}' | sort | paste -sd, -)"
rec tags_same_id "$( [ "$(dk images tvm-version --format '{{.ID}}' | sort -u | wc -l)" = 1 ] && echo yes || echo no)"
rec run_142 "$(dk run --rm tvm-version:1.4.2)"
for t in 1.4.2 1.4 1 latest; do dk tag "tvm-version:$t" "$REG/tvm/version:$t"; dk push -q "$REG/tvm/version:$t" >/dev/null; done
rec registry_tags "$(curl -s "http://$REG/v2/tvm/version/tags/list" | jq -c .tags)"
d142=$(remote_digest tvm/version 1.4.2)
rec digests_equal "$( [ "$d142" = "$(remote_digest tvm/version latest)" ] && [ "$d142" = "$(remote_digest tvm/version 1)" ] && echo yes || echo no)"

step "2. A new patch release moves the floating tags"
dk build -q --label course.lab=tvm -t tvm-version:1.4.3 --build-arg VERSION=1.4.3 "$APP" > "$LAB/logs/build-143.log" 2>&1
for t in 1.4.3 1.4 1 latest; do dk tag tvm-version:1.4.3 "$REG/tvm/version:$t"; dk push -q "$REG/tvm/version:$t" >/dev/null; done
d143=$(remote_digest tvm/version 1.4.3)
rec latest_moved "$( [ "$(remote_digest tvm/version latest)" = "$d143" ] && [ "$d143" != "$d142" ] && echo yes || echo no)"
rec pinned_unchanged "$( [ "$(remote_digest tvm/version 1.4.2)" = "$d142" ] && echo yes || echo no)"
dk rmi -f "$REG/tvm/version:latest" "$REG/tvm/version:1.4.2" >/dev/null 2>&1 || true
dk pull -q "$REG/tvm/version:latest" >/dev/null; rec pull_latest "$(dk run --rm "$REG/tvm/version:latest")"
full142=$(curl -s -I -H 'Accept: application/vnd.docker.distribution.manifest.v2+json, application/vnd.oci.image.manifest.v1+json' "http://$REG/v2/tvm/version/manifests/1.4.2" | tr -d '\r' | awk -F': ' 'tolower($1)=="docker-content-digest"{print $2}')
dk pull -q "$REG/tvm/version@$full142" >/dev/null; rec pull_by_digest "$(dk run --rm "$REG/tvm/version@$full142")"
rec registry_tags_after "$(curl -s "http://$REG/v2/tvm/version/tags/list" | jq -c .tags)"

step "3. Tag rules and build metadata"
set +e
rec bad_uppercase_repo "$(dk tag tvm-version:1.4.3 tvm-Version:1 2>&1 | grep -o 'invalid reference format[a-z: ]*' | head -1)"
rec bad_plus_tag "$(dk tag tvm-version:1.4.3 tvm-version:1.4.3+build.7 2>&1 | grep -o 'invalid reference format' | head -1)"
rec bad_long_tag "$(dk tag tvm-version:1.4.3 "tvm-version:$(printf 'a%.0s' $(seq 129))" 2>&1 | grep -o 'invalid reference format' | head -1)"
set -e
REV=$(printf '%s' "lab-$(date +%s)" | sha1sum | cut -c1-7)
CREATED=$(date -u +%Y-%m-%dT%H:%M:%SZ)
dk build -q --label course.lab=tvm -t tvm-version:1.5.0 -t "tvm-version:sha-$REV" --build-arg VERSION=1.5.0 --build-arg REVISION=$REV --build-arg CREATED=$CREATED "$APP" > "$LAB/logs/build-150.log" 2>&1
rec label_version "$(dk image inspect tvm-version:1.5.0 --format '{{index .Config.Labels "org.opencontainers.image.version"}}')"
rec label_revision_matches "$( [ "$(dk image inspect tvm-version:1.5.0 --format '{{index .Config.Labels "org.opencontainers.image.revision"}}')" = "$REV" ] && echo yes || echo no)"
rec sha_tag_same_image "$( [ "$(imgid tvm-version:1.5.0)" = "$(imgid tvm-version:sha-$REV)" ] && echo yes || echo no)"

step "4. Platforms: what this machine is"
rec host_arch "$(uname -m)"
rec docker_platform "$(dk version --format '{{.Server.Os}}/{{.Server.Arch}}')"
rec default_builder_platforms "$(dk buildx inspect default | awk -F': *' '/^Platforms:/{print $2}' | tr -d ' ')"
rec golang_index_platforms "$(dk buildx imagetools inspect golang:alpine | grep -c 'Platform: *linux/')"

step "5. Build one image for two architectures"
dk buildx rm tvm-builder >/dev/null 2>&1 || true
dk buildx create --name tvm-builder --driver docker-container --driver-opt network=host \
  --driver-opt image=moby/buildkit:buildx-stable-1 >/dev/null
s=$(date +%s)
dk buildx build --builder tvm-builder --label course.lab=tvm --platform linux/amd64,linux/arm64 --build-arg VERSION=2.0.0 \
  -t "$REG/tvm/version:2.0.0" --push "$APP" > "$LAB/logs/build-multi.log" 2>&1
rec multi_build_s "$(( $(date +%s) - s ))"
rec multi_building_on "$(grep -o 'building on [a-z0-9/]* for [a-z0-9/]*' "$LAB/logs/build-multi.log" | sort -u | paste -sd'|' -)"
INS=$(dk buildx imagetools inspect "$REG/tvm/version:2.0.0")
rec index_media_type "$(echo "$INS" | awk '/^MediaType:/{print $2; exit}')"
rec index_platforms "$(echo "$INS" | awk '/Platform:/{print $2}' | grep -v unknown | sort | paste -sd, -)"
rec index_attestations "$(echo "$INS" | grep -c 'attestation-manifest')"
rec builder_platforms "$(dk buildx inspect tvm-builder | awk -F': *' '/^Platforms:/{print $2; exit}' | tr -d ' ')"

step "6. Pull each platform and look inside"
dk rmi -f tvm-version:2.0.0-amd64 tvm-version:2.0.0-arm64 >/dev/null 2>&1 || true
dk pull -q --platform linux/amd64 "$REG/tvm/version:2.0.0" >/dev/null; dk tag "$REG/tvm/version:2.0.0" tvm-version:2.0.0-amd64
dk pull -q --platform linux/arm64 "$REG/tvm/version:2.0.0" >/dev/null; dk tag "$REG/tvm/version:2.0.0" tvm-version:2.0.0-arm64
rec pulled_arch_amd64 "$(dk image inspect tvm-version:2.0.0-amd64 --format '{{.Os}}/{{.Architecture}}')"
rec pulled_arch_arm64 "$(dk image inspect tvm-version:2.0.0-arm64 --format '{{.Os}}/{{.Architecture}}')"
rec run_amd64 "$(dk run --rm tvm-version:2.0.0-amd64)"
set +e; armout=$(dk run --rm tvm-version:2.0.0-arm64 2>&1); armrc=$?; set -e
rec run_arm64_exit "$armrc"
rec run_arm64_error "$(echo "$armout" | grep -o 'exec format error' | head -1)"
mkdir -p "$LAB/logs/bin"
for a in amd64 arm64; do c=$(dk create "tvm-version:2.0.0-$a"); dk cp "$c:/version" "$LAB/logs/bin/version-$a" >/dev/null; dk rm "$c" >/dev/null
  rec "file_$a" "$(file -b "$LAB/logs/bin/version-$a" | cut -d, -f1-2)"; done

echo
rec images_built "$(dk images --format '{{.Repository}}' | grep -c 'tvm')"
echo "Results saved to $OUT. Run ./verify.sh next."
