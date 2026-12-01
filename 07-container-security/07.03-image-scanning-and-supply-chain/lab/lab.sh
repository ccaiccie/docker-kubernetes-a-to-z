#!/usr/bin/env bash
# Lesson 07.03 lab: scanning, SBOMs, provenance and signing, all local.
# Resources: containers/builder/network/volume named sc-*, a registry on 127.0.0.1:5002,
# images labelled course.lab=sc. Trivy scans "docker save" tarballs (no Docker socket).
# cosign signs with a local key on an internal network: nothing is sent to public services.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD; W=$LAB/work; OUT=$LAB/results.txt
REG=localhost:5002
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
TRIVY=aquasec/trivy:latest; COSIGN=ghcr.io/sigstore/cosign/cosign:latest
trivy() { dk run --rm -v sc-trivy-cache:/root/.cache/trivy -v "$W:/in:ro" "$TRIVY" image --quiet "$@"; }
save() { dk save -o "$W/$2.tar" "$1"; }
counts() { jq -r '[.Results[]?.Vulnerabilities[]?.Severity] | "total=\(length) critical=\(map(select(.=="CRITICAL"))|length) high=\(map(select(.=="HIGH"))|length)"' "$1"; }
cosign() { dk run --rm --network sc-net -u "$(id -u):$(id -g)" -e HOME=/tmp -e COSIGN_PASSWORD=lab-only-password \
  -v "$W/keys:/keys" -w /keys "$COSIGN" "$@"; }

for img in "$TRIVY" "$COSIGN" docker/buildkit-syft-scanner:stable-1 alpine:latest alpine:3.24 golang:alpine \
           gcr.io/distroless/static-debian13:nonroot registry:3 moby/buildkit:buildx-stable-1; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull -q "$img" >/dev/null && touch "$LAB/.pulled-$(echo "$img" | tr ':/' '__')"; fi
done
"$LAB/cleanup.sh" --keep-base >/dev/null 2>&1 || true
: > "$OUT"; mkdir -p "$W/keys"

step "1. Scan base images (Trivy, from docker save tarballs)"
for pair in "alpine:latest alpine-latest" "alpine:3.24 alpine-324" "golang:alpine golang-alpine" "gcr.io/distroless/static-debian13:nonroot distroless"; do
  set -- $pair; save "$1" "$2"
  trivy --format json --input "/in/$2.tar" > "$W/$2.json"
  rec "scan_$2" "os=$(jq -r '"\(.Metadata.OS.Family) \(.Metadata.OS.Name)"' "$W/$2.json") $(counts "$W/$2.json") created=$(dk image inspect -f '{{.Created}}' "$1" | cut -c1-10)"
done
rec trivy_db_updated "$(dk run --rm -v sc-trivy-cache:/c:ro alpine:3.24 cat /c/db/metadata.json | jq -r .UpdatedAt | cut -c1-10)"
rec trivy_version "$(dk run --rm "$TRIVY" --version | awk '/^Version:/{print $2}')"

step "2. A gate for CI: --exit-code 1 --severity CRITICAL"
for t in alpine-latest alpine-324 distroless; do
  set +e; trivy --exit-code 1 --severity CRITICAL --input "/in/$t.tar" >/dev/null 2>&1; rc=$?; set -e
  rec "gate_$t" "$rc"
done

step "3. Secret scanning finds the deleted token"
printf 'ghp_%s' "$(head -c 60 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | head -c 36)" > "$LAB/leak/token.txt"
dk build -q --label course.lab=sc -t sc-leak:1 "$LAB/leak" >/dev/null; rm -f "$LAB/leak/token.txt"
rec leak_file_in_final_fs "$(dk run --rm sc-leak:1 test -e /tmp/token.txt && echo yes || echo no)"
save sc-leak:1 leak; trivy --scanners secret --format json --input /in/leak.tar > "$W/leak.json"
rec secret_findings "$(jq -r '[.Results[]? | select(.Secrets) | .Target as $t | .Secrets[] | "\($t) \(.RuleID) \(.Severity)"] | join("; ")' "$W/leak.json")"

step "4. SBOM and provenance attestations from BuildKit"
dk run -d --name sc-registry -p 127.0.0.1:5002:5000 -v sc-registry-data:/var/lib/registry registry:3 >/dev/null
for _ in $(seq 50); do curl -s "http://$REG/v2/" >/dev/null && break; sleep 0.2; done
dk buildx create --name sc-builder --driver docker-container --driver-opt network=host \
  --driver-opt image=moby/buildkit:buildx-stable-1 >/dev/null
dk buildx build --builder sc-builder --sbom=true --provenance=mode=max --label course.lab=sc \
  -t "$REG/sc/app:1" --push "$LAB/app" > "$W/build.log" 2>&1
dk buildx imagetools inspect "$REG/sc/app:1" --format '{{json .SBOM}}' > "$W/sbom.json"
dk buildx imagetools inspect "$REG/sc/app:1" --format '{{json .Provenance}}' > "$W/provenance.json"
rec sbom_format "$(jq -r 'keys[0]' "$W/sbom.json")"
rec sbom_packages "$(jq '.SPDX.packages | length' "$W/sbom.json")"
rec sbom_package_names "$(jq -r '[.SPDX.packages[].name] | sort | join(",")' "$W/sbom.json")"
rec provenance_frontend "$(jq -r '.SLSA.buildDefinition.externalParameters.request.frontend' "$W/provenance.json")"
rec provenance_bases "$(jq -r '[.SLSA.buildDefinition.resolvedDependencies[].uri | select(test("golang|distroless")) | sub("\\?.*";"")] | sort | join(",")' "$W/provenance.json")"
DIG=$(dk buildx imagetools inspect "$REG/sc/app:1" --format '{{json .Manifest}}' | jq -r .digest)
echo "$DIG" > "$W/digest-v1"

step "5. Sign and verify with cosign (local key, no public services)"
dk network create --internal sc-net >/dev/null
dk network connect --alias sc-registry sc-net sc-registry
R=sc-registry:5000/sc/app
cosign generate-key-pair >/dev/null 2>&1
rec keys_created "$(ls "$W/keys" | sort | paste -sd, -)"
cosign signing-config create --out offline-signing-config.json >/dev/null 2>&1
rec default_sign_offline "$(cosign sign --key cosign.key --allow-http-registry --yes "$R@$DIG" 2>&1 | grep -o -m1 'tuf-repo-cdn.sigstore.dev' || echo none)"
cosign sign --key cosign.key --signing-config offline-signing-config.json --allow-http-registry --yes "$R@$DIG" >/dev/null 2>&1
V() { cosign verify --key "$1" --insecure-ignore-tlog=true --allow-http-registry "$2" >/dev/null 2>&1 && echo verified || echo failed; }
rec verify_by_digest "$(V cosign.pub "$R@$DIG")"
rec verify_by_tag "$(V cosign.pub "$R:1")"
mkdir -p "$W/otherkey"; dk run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp -e COSIGN_PASSWORD=x -v "$W/otherkey:/k" -w /k "$COSIGN" generate-key-pair >/dev/null 2>&1
cp "$W/otherkey/cosign.pub" "$W/keys/other.pub"
rec verify_wrong_key "$(V other.pub "$R@$DIG")"

step "6. Someone moves the tag to a new, unsigned image"
sed -i 's/version one/version two/' "$LAB/app/main.go"
dk buildx build --builder sc-builder --label course.lab=sc -t "$REG/sc/app:1" --push "$LAB/app" >/dev/null 2>&1
sed -i 's/version two/version one/' "$LAB/app/main.go"
DIG2=$(dk buildx imagetools inspect "$REG/sc/app:1" --format '{{json .Manifest}}' | jq -r .digest)
rec tag_moved "$( [ "$DIG2" != "$DIG" ] && echo yes || echo no)"
rec verify_moved_tag "$(V cosign.pub "$R:1")"
rec verify_original_digest "$(V cosign.pub "$R@$DIG")"

echo
echo "Results saved to $OUT. Run ./verify.sh next."
