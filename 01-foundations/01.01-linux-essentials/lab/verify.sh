#!/usr/bin/env bash
# Re-runs key checks in a fresh disposable container. PASS/FAIL per check.
set -uo pipefail
pass=0; fail=0
c() { docker run --rm alpine sh -c "$1" 2>/dev/null; }
check() { if [ "$2" = "$3" ]; then echo "PASS  $1"; pass=$((pass+1)); else echo "FAIL  $1 (got '$2', expected '$3')"; fail=$((fail+1)); fi; }
check "containers run as root by default (uid 0)"   "$(c 'id -u')" "0"
check "chmod 640 shows -rw-r-----"                  "$(c 'touch f; chmod 640 f; ls -l f | cut -c1-10')" "-rw-r-----"
check "chmod 755 dir shows drwxr-xr-x"              "$(c 'mkdir d; chmod 755 d; ls -ld d | cut -c1-10')" "drwxr-xr-x"
check "other user denied on 640 file (exit 1)"      "$(c 'echo x>/tmp/f; chmod 640 /tmp/f; adduser -D mike; su mike -c "cat /tmp/f" >/dev/null 2>&1; echo $?')" "1"
check "grep with no match exits 1"                  "$(c 'grep nosuchthing /etc/passwd; echo $?')" "1"
check "2>/dev/null hides the error, status stays 1" "$(c 'ls /nope 2>/dev/null; echo $?')" "1"
check "export passes a variable to a child"         "$(c 'export G=hi; sh -c "echo \$G"')" "hi"
check "PID 1 in a container is its main command"   "$(c 'tr "\0" " " </proc/1/cmdline | cut -d" " -f1')" "sh"
check "container kernel == host kernel"             "$(c 'uname -r')" "$(uname -r)"
echo; echo "$pass passed, $fail failed"; [ "$fail" -eq 0 ]
