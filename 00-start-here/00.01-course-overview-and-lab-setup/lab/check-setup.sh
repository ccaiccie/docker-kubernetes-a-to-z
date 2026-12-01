#!/usr/bin/env bash
# Lesson 00.01 setup check. READ-ONLY: changes nothing, installs nothing.
# PASS = ready · WARN = needed later (module shown) · FAIL = needed now
set -uo pipefail
pass=0; warn=0; fail=0
p() { printf '\033[1;32mPASS\033[0m  %-22s %s\n' "$1" "$2"; pass=$((pass+1)); }
w() { printf '\033[1;33mWARN\033[0m  %-22s %s\n' "$1" "$2"; warn=$((warn+1)); }
f() { printf '\033[1;31mFAIL\033[0m  %-22s %s\n' "$1" "$2"; fail=$((fail+1)); }

echo "== System"
os=$( (. /etc/os-release 2>/dev/null && echo "$PRETTY_NAME") || sw_vers -productVersion 2>/dev/null || uname -s)
mem=$(awk '/MemTotal/{printf "%.1f GiB", $2/1048576}' /proc/meminfo 2>/dev/null || echo "?")
cpus=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo "?")
echo "      OS: $os · memory: $mem · CPUs: $cpus · arch: $(uname -m)"

echo "== Needed now (modules 01–07)"
if command -v docker >/dev/null; then
  p "docker CLI" "$(docker version --format '{{.Client.Version}}' 2>/dev/null)"
  if sv=$(docker version --format '{{.Server.Version}}' 2>/dev/null) && [ -n "$sv" ]; then
    p "daemon (no sudo)" "Docker Engine $sv"
  elif sudo -n docker version >/dev/null 2>&1; then
    f "daemon (no sudo)" "works only with sudo: sudo usermod -aG docker \$USER, then log out/in or run: newgrp docker"
  else
    f "daemon (no sudo)" "cannot reach the daemon: is it running (systemctl status docker)? are you in the docker group?"
  fi
  docker buildx version >/dev/null 2>&1 && p "buildx plugin" "$(docker buildx version | awk '{print $2}')" || f "buildx plugin" "install docker-buildx-plugin"
  docker compose version >/dev/null 2>&1 && p "compose plugin" "$(docker compose version --short)" || f "compose plugin" "install docker-compose-plugin (needed in module 06)"
else
  f "docker CLI" "not installed: Linux → Docker Engine (docs.docker.com/engine/install), Mac/Windows → Docker Desktop"
fi
command -v curl >/dev/null && p "curl" "$(curl --version | head -1 | awk '{print $2}')" || f "curl" "install curl"
command -v git  >/dev/null && p "git"  "$(git --version | awk '{print $3}')" || w "git" "useful for cloning the labs"

echo "== Needed later"
command -v kind    >/dev/null && p "kind"    "$(kind version | awk '{print $2}')"               || w "kind"    "needed from module 08 (install in lesson 08.03)"
command -v kubectl >/dev/null && p "kubectl" "$(kubectl version --client 2>/dev/null | head -1)" || w "kubectl" "needed from module 08 (install in lesson 08.03)"
command -v helm    >/dev/null && p "helm"    "$(helm version --short 2>/dev/null)"              || w "helm"    "needed from module 19"

echo; echo "$pass pass · $warn warn · $fail fail"
[ "$fail" -eq 0 ] && echo "Ready for lesson 01.01." || echo "Fix the FAIL lines before module 02."
[ "$fail" -eq 0 ]
