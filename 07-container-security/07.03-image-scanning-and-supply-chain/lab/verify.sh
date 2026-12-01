#!/usr/bin/env bash
# Checks results.txt from ./lab.sh. Exit code 0 only if every check passes.
# Vulnerability counts change as the database is updated, so those checks test
# consistency (the gate agrees with the counts) rather than exact numbers.
cd "$(dirname "$0")"
R=results.txt
[ -f "$R" ] || { echo "run ./lab.sh first"; exit 1; }
pass=0; fail=0
v() { grep -m1 "^$1=" "$R" | cut -d= -f2-; }
ok() { echo "PASS  $1"; pass=$((pass+1)); }
no() { echo "FAIL  $1 (got '$2')"; fail=$((fail+1)); }
check() { if [ "$(v "$1")" = "$2" ]; then ok "$3"; else no "$3" "$(v "$1")"; fi; }
num() { v "$1" | grep -o "$2=[0-9]*" | cut -d= -f2; }
for t in alpine-latest alpine-324 golang-alpine distroless; do
  [ -n "$(num scan_$t total)" ] && ok "Trivy scanned $t ($(v scan_$t | cut -d' ' -f1-3))" || no "scan $t" "$(v scan_$t)"
done
[ "$(num scan_distroless total)" -le "$(num scan_alpine-324 total)" ] && ok "distroless has no more findings than alpine:3.24" || no "distroless vs alpine" "$(v scan_distroless)"
[ -n "$(v trivy_db_updated)" ] && ok "the vulnerability database date is recorded" || no "db date" ""
for t in alpine-latest alpine-324 distroless; do
  want=0; [ "$(num scan_$t critical)" -gt 0 ] && want=1
  check "gate_$t" "$want" "the CRITICAL gate for $t exits $want (critical=$(num scan_$t critical))"
done
check leak_file_in_final_fs no "the deleted token file is gone from the final filesystem"
check secret_findings "/tmp/token.txt github-pat CRITICAL" "...but Trivy's secret scanner finds it in a layer"
check sbom_format SPDX "BuildKit attached an SPDX SBOM"
[ "$(v sbom_packages)" -ge 5 ] && ok "the SBOM lists $(v sbom_packages) packages" || no "sbom packages" "$(v sbom_packages)"
v sbom_package_names | grep -q 'scapp' && v sbom_package_names | grep -q 'stdlib' && ok "...including the app module and the Go stdlib" || no "sbom names" "$(v sbom_package_names)"
check provenance_frontend dockerfile.v0 "provenance records the Dockerfile frontend"
v provenance_bases | grep -q golang && v provenance_bases | grep -q distroless && ok "...and both base images" || no "provenance bases" "$(v provenance_bases)"
check keys_created "cosign.key,cosign.pub" "cosign generated a key pair"
check default_sign_offline tuf-repo-cdn.sigstore.dev "cosign's default mode tries to reach public Sigstore (blocked here)"
check verify_by_digest verified "the signature verifies by digest"
check verify_by_tag verified "...and by tag"
check verify_wrong_key failed "a different public key does not verify it"
check tag_moved yes "the tag was moved to a new image"
check verify_moved_tag failed "the moved tag fails verification"
check verify_original_digest verified "the original digest still verifies"
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
