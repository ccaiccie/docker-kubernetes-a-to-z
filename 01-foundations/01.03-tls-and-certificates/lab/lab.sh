#!/usr/bin/env bash
# Lesson 01.03 lab: be your own CA, run HTTPS locally, break TLS on purpose.
# Needs openssl + curl. Listens ONLY on 127.0.0.1 (8443, 8444). All files go in ./certs.
set -uo pipefail
cd "$(dirname "$0")"
for b in openssl curl; do command -v $b >/dev/null || { echo "missing: $b"; exit 1; }; done
step() { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }
run()  { printf '\033[1;36m$ %s\033[0m\n' "$*"; bash -c "$*"; echo "  (exit status: $?)"; }
H=app.example.test; R="--resolve $H:8443:127.0.0.1"
rm -rf certs; mkdir certs; cd certs; : > ../results.txt

step "1. Create a private root CA"
openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/O=TLS Lab/CN=TLS Lab Root CA" -keyout ca.key -out ca.crt 2>/dev/null
run "openssl x509 -in ca.crt -noout -subject -ext basicConstraints"

step "2. Key + CSR for $H, signed by our CA with a subjectAltName"
openssl req -newkey rsa:2048 -nodes -subj "/CN=$H" -keyout app.key -out app.csr 2>/dev/null
printf "subjectAltName=DNS:$H\nbasicConstraints=CA:FALSE\nextendedKeyUsage=serverAuth\n" > app.ext
openssl x509 -req -in app.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -extfile app.ext -out app.crt 2>/dev/null
echo "issued app.crt (30 days)"

step "3. Inspect and verify the certificate"
run "openssl x509 -in app.crt -noout -subject -issuer -dates -ext subjectAltName,basicConstraints"
run "openssl verify -CAfile ca.crt app.crt"

step "4. Start an HTTPS server on 127.0.0.1:8443"
openssl s_server -accept 127.0.0.1:8443 -cert app.crt -key app.key -www -quiet >/dev/null 2>&1 & echo $! > ../.server1.pid; sleep 1

step "5. curl three ways"
run "curl -sS -o /dev/null https://$H:8443/ $R"
echo "no_ca_exit=$(curl -s -o /dev/null https://$H:8443/ $R; echo $?)" >> ../results.txt
run "curl -sS -o /dev/null -w 'HTTP %{http_code}\n' --cacert ca.crt https://$H:8443/ $R"
echo "with_ca_code=$(curl -s -o /dev/null -w '%{http_code}' --cacert ca.crt https://$H:8443/ $R)" >> ../results.txt
run "curl -sS -o /dev/null --cacert ca.crt https://wrong.example.test:8443/ --resolve wrong.example.test:8443:127.0.0.1"
echo "wrong_name_exit=$(curl -s -o /dev/null --cacert ca.crt https://wrong.example.test:8443/ --resolve wrong.example.test:8443:127.0.0.1; echo $?)" >> ../results.txt

step "6. -k hides the mismatch (never do this in production)"
run "curl -sk -o /dev/null -w 'HTTP %{http_code}\n' https://wrong.example.test:8443/ --resolve wrong.example.test:8443:127.0.0.1"

step "7. openssl s_client: version, cipher, chain; then try TLS 1.1"
run "echo | openssl s_client -connect 127.0.0.1:8443 -servername $H -CAfile ca.crt 2>/dev/null | grep -E 'Protocol|Cipher is| s:| i:|Verify return code'"
echo "proto='$(echo | openssl s_client -connect 127.0.0.1:8443 -servername $H -CAfile ca.crt 2>/dev/null | grep -o 'New, TLSv1\.[0-9]' | head -1)'" >> ../results.txt
run "echo | openssl s_client -connect 127.0.0.1:8443 -tls1_1 2>&1 | grep -iE 'no protocols|alert|wrong version' | head -1"
kill "$(cat ../.server1.pid)" 2>/dev/null; rm -f ../.server1.pid

step "8. Mutual TLS on 127.0.0.1:8444 (server requires a client certificate)"
openssl req -newkey rsa:2048 -nodes -subj "/CN=lab-client" -keyout client.key -out client.csr 2>/dev/null
printf "extendedKeyUsage=clientAuth\n" > client.ext
openssl x509 -req -in client.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -extfile client.ext -out client.crt 2>/dev/null
openssl s_server -accept 127.0.0.1:8444 -cert app.crt -key app.key -CAfile ca.crt -Verify 1 -www -quiet >/dev/null 2>&1 & echo $! > ../.server2.pid; sleep 1
run "curl -sS -o /dev/null --cacert ca.crt https://$H:8444/ --resolve $H:8444:127.0.0.1"
echo "mtls_no_cert_exit=$(curl -s -o /dev/null --cacert ca.crt https://$H:8444/ --resolve $H:8444:127.0.0.1; echo $?)" >> ../results.txt
run "curl -sS -o /dev/null -w 'HTTP %{http_code}\n' --cacert ca.crt --cert client.crt --key client.key https://$H:8444/ --resolve $H:8444:127.0.0.1"
echo "mtls_cert_code=$(curl -s -o /dev/null -w '%{http_code}' --cacert ca.crt --cert client.crt --key client.key https://$H:8444/ --resolve $H:8444:127.0.0.1)" >> ../results.txt
kill "$(cat ../.server2.pid)" 2>/dev/null; rm -f ../.server2.pid
echo "checkend=$(openssl x509 -checkend 0 -noout -in app.crt >/dev/null; echo $?)" >> ../results.txt
echo "san=$(openssl x509 -in app.crt -noout -ext subjectAltName | tail -1 | tr -d ' ')" >> ../results.txt
echo; echo "Servers stopped. Next: ./verify.sh   then   ./cleanup.sh"
