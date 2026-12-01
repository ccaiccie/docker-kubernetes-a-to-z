#!/usr/bin/env bash
# Lesson 07.01 lab: least-privilege containers. Containers and images are named lp-*.
# Builds lp-tools:1 (a small Go probe). Publishes 127.0.0.1:8170 in step 8 only.
set -euo pipefail
cd "$(dirname "$0")"
LAB=$PWD
OUT=$LAB/results.txt
rec() { echo "$1=$2" >> "$OUT"; echo "   -> $1 = $2"; }
step() { echo; echo "=== $* ==="; }
dk() { if docker info >/dev/null 2>&1; then docker "$@"; else sg docker -c "docker $(printf '%q ' "$@")"; fi; }
lp() { dk run --rm "$@"; }            # lp <docker run options...> lp-tools:1 <command>
field() { grep -o "$1=[^ ]*" | head -1 | cut -d= -f2; }

for img in golang:alpine alpine:latest nginx:alpine; do
  if ! dk image inspect "$img" >/dev/null 2>&1; then dk pull "$img" && touch "$LAB/.pulled-${img//[:\/]/_}"; fi
done
"$LAB/cleanup.sh" --keep-image >/dev/null 2>&1 || true
: > "$OUT"
dk build -q --label course.lab=lp -t lp-tools:1 "$LAB/tool" >/dev/null

step "1. The defaults: who is a container?"
W=$(lp lp-tools:1 lp who)
rec default_uid "$(echo "$W" | field uid)"
rec default_caps "$(echo "$W" | field caps)"
rec default_cap_list "$(echo "$W" | grep -o '\[.*\]')"
rec default_seccomp "$(echo "$W" | field seccomp)"
rec default_no_new_privs "$(echo "$W" | field no_new_privs)"
rec daemon_security_options "$(dk info --format '{{range .SecurityOptions}}{{.}} {{end}}' | grep -o 'name=[a-z]*' | cut -d= -f2 | sort | paste -sd, -)"
mkdir -p "$LAB/work"
lp -v "$LAB/work:/out" alpine:latest touch /out/made-by-container-root
lp --user "$(id -u):$(id -g)" -v "$LAB/work:/out" alpine:latest touch /out/made-by-your-uid
rec host_owner_container_root "$(stat -c %u "$LAB/work/made-by-container-root")"
rec host_owner_with_user_flag "$(stat -c %u "$LAB/work/made-by-your-uid")"

step "2. A non-root user"
W=$(lp --user 1000:1000 lp-tools:1 lp who)
rec user_uid "$(echo "$W" | field uid)"
rec user_caps "$(echo "$W" | field caps)"

step "3. Root is a bundle of capabilities"
rec root_reads_600_file "$(lp lp-tools:1 cat /home/secret.txt >/dev/null 2>&1 && echo yes || echo no)"
rec without_dac_override "$(lp --cap-drop DAC_OVERRIDE lp-tools:1 cat /home/secret.txt 2>&1 | grep -o 'Permission denied' || echo readable)"
rec root_chown "$(lp lp-tools:1 lp chown /home/owned-by-root 2>&1 || true)"
rec root_chown_cap_drop_all "$(lp --cap-drop ALL lp-tools:1 lp chown /home/owned-by-root 2>&1 || true)"
rec cap_drop_all_caps "$(lp --cap-drop ALL lp-tools:1 lp who | field caps)"
ng() { dk run -d --name lp-nginx "$@" nginx:alpine >/dev/null; sleep 2
  local st; st=$(dk inspect -f '{{.State.Status}}' lp-nginx)
  local err; err=$(dk logs lp-nginx 2>&1 | grep -o -m1 -E '(chown|setgid|setuid)\([^)]*\) failed \([^)]*\)' || true)
  local http; http=$(dk exec lp-nginx wget -T 3 -qO /dev/null -S http://127.0.0.1/ 2>&1 | grep -o -m1 'HTTP/1.1 [0-9]*' || echo none)
  dk rm -f lp-nginx >/dev/null; echo "$st | ${err:-no error} | ${http}"; }
rec nginx_cap_drop_all "$(ng --cap-drop ALL)"
rec nginx_chown_only "$(ng --cap-drop ALL --cap-add CHOWN)"
rec nginx_three_caps "$(ng --cap-drop ALL --cap-add CHOWN --cap-add SETUID --cap-add SETGID)"

step "4. setuid binaries and no-new-privileges"
W=$(lp --user 1000:1000 lp-tools:1 lp-suid who)
rec suid_uid "$(echo "$W" | field uid)"; rec suid_euid "$(echo "$W" | field euid)"; rec suid_caps "$(echo "$W" | field caps)"
W=$(lp --user 1000:1000 --security-opt no-new-privileges lp-tools:1 lp-suid who)
rec nnp_euid "$(echo "$W" | field euid)"; rec nnp_caps "$(echo "$W" | field caps)"; rec nnp_flag "$(echo "$W" | field no_new_privs)"

step "5. A read-only root filesystem"
rec readonly_write "$(lp --read-only alpine:latest touch /x 2>&1 | grep -o 'Read-only file system' || echo writable)"
rec readonly_tmpfs_write "$(lp --read-only --tmpfs /tmp alpine:latest sh -c 'touch /tmp/x && echo ok' 2>&1)"

step "6. seccomp: the syscall filter"
rec seccomp_default_keyctl "$(lp lp-tools:1 lp keyctl 2>&1 || true)"
W=$(lp --security-opt seccomp=unconfined lp-tools:1 lp who)
rec unconfined_seccomp_mode "$(echo "$W" | field seccomp)"
rec unconfined_keyctl "$(lp --security-opt seccomp=unconfined lp-tools:1 lp keyctl 2>&1 | sed 's/ (keyring [0-9]*)//' || true)"

step "7. Resource limits: --pids-limit"
rec spawn_with_limit_20 "$(lp --pids-limit 20 lp-tools:1 lp spawn 50)"
rec spawn_without_limit "$(lp lp-tools:1 lp spawn 50)"

step "8. All together: a hardened service"
dk run -d --name lp-app --user 65532:65532 --cap-drop ALL --read-only --tmpfs /tmp \
  --security-opt no-new-privileges --pids-limit 100 --memory 64m \
  -p 127.0.0.1:8170:8080 lp-tools:1 lp web >/dev/null
for _ in $(seq 40); do curl -s -m 2 http://127.0.0.1:8170/ | grep -q hardened && break; sleep 0.25; done
rec hardened_response "$(curl -s http://127.0.0.1:8170/ | sed 's/served by [0-9a-f]*/served by <container>/')"
W=$(dk exec lp-app lp who)
rec hardened_who "$(echo "$W" | sed 's/ \[\]//')"
rec hardened_inspect "$(dk inspect -f 'user={{.Config.User}} readonly={{.HostConfig.ReadonlyRootfs}} capdrop={{.HostConfig.CapDrop}} secopt={{.HostConfig.SecurityOpt}} pids={{.HostConfig.PidsLimit}} mem={{.HostConfig.Memory}}' lp-app)"
dk rm -f lp-app >/dev/null

echo
echo "Results saved to $OUT. Run ./verify.sh next."
