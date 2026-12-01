#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "$0")"; [ -f results.txt ] || { echo "run ./lab.sh first"; exit 1; }; . ./results.txt
pass=0; fail=0
check() { if eval "$2"; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1"; fail=$((fail+1)); fi; }
check "CA certificate has CA:TRUE"                  'openssl x509 -in certs/ca.crt -noout -ext basicConstraints | grep -q "CA:TRUE"'
check "server cert SAN is DNS:app.example.test"     '[ "$san" = "DNS:app.example.test" ]'
check "chain verifies against our CA"               'openssl verify -CAfile certs/ca.crt certs/app.crt >/dev/null 2>&1'
check "without our CA: curl exit 60 (unknown CA)"   '[ "$no_ca_exit" = 60 ]'
check "with --cacert: HTTP 200"                     '[ "$with_ca_code" = 200 ]'
check "wrong name: curl exit 60 (SAN mismatch)"     '[ "$wrong_name_exit" = 60 ]'
check "negotiated TLS 1.3"                          '[ "$proto" = "New, TLSv1.3" ]'
check "mTLS without client cert fails (exit 56)"    '[ "$mtls_no_cert_exit" = 56 ]'
check "mTLS with client cert: HTTP 200"             '[ "$mtls_cert_code" = 200 ]'
check "certificate not expired (checkend 0)"        '[ "$checkend" = 0 ]'
echo; echo "$pass passed, $fail failed"; [ "$fail" -eq 0 ]
