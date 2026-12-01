#!/usr/bin/env bash
# Stops any lab server still running and deletes ./certs (including all generated private keys).
cd "$(dirname "$0")"
for f in .server1.pid .server2.pid; do [ -f $f ] && kill "$(cat $f)" 2>/dev/null; rm -f $f; done
rm -rf certs results.txt
echo "cleanup done: $(ss -ltn 2>/dev/null | grep -cE '127.0.0.1:844[34] ') lab listeners left"
