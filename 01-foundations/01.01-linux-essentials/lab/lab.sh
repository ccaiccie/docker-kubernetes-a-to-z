#!/usr/bin/env bash
# Lesson 01.01 lab: a guided Linux tour inside a disposable Alpine container, plus read-only host commands.
# Creates nothing that outlives the run (container uses --rm).
set -uo pipefail
cd "$(dirname "$0")"
docker image inspect alpine >/dev/null 2>&1 || { docker pull -q alpine >/dev/null && touch .pulled-alpine; }
printf '\033[1;34m### Inside a disposable Alpine container (lx-tour)\033[0m\n'
docker run --rm --name lx-tour --hostname lx-tour -v "$PWD/tour.sh:/tour.sh:ro" alpine sh /tour.sh
printf '\n\033[1;34m### On your host (read-only)\033[0m\n'
echo "\$ uname -r            -> $(uname -r)    (same kernel as inside the container)"
echo "\$ grep PRETTY /etc/os-release -> $(grep PRETTY_NAME /etc/os-release 2>/dev/null | cut -d= -f2)"
echo "\$ ss -ltn (first lines)"; ss -ltn 2>/dev/null | head -6
echo "\$ systemctl is-active docker -> $(systemctl is-active docker 2>/dev/null || echo 'n/a (no systemd here)')"
echo; echo "Next: ./verify.sh"
