#!/bin/sh
# Runs INSIDE a disposable Alpine container (see lab.sh). Safe to break anything here.
run() { printf '\n\033[1;36m$ %s\033[0m\n' "$*"; sh -c "$*"; echo "  (exit status: $?)"; }
part() { printf '\n\033[1;34m=== %s ===\033[0m\n' "$*"; }

part "1. Who am I, and the filesystem tree"
run 'whoami'
run 'id'
run 'ls /'
run 'cat /etc/os-release | head -2'

part "2. Files: create, append, copy, move, list"
cd /tmp
run 'mkdir -p /tmp/demo/sub'
run 'echo hello > /tmp/demo/a.txt && echo world >> /tmp/demo/a.txt && cat /tmp/demo/a.txt'
run 'cp /tmp/demo/a.txt /tmp/demo/b.txt && mv /tmp/demo/b.txt /tmp/demo/sub/ && ls -l /tmp/demo /tmp/demo/sub'
run 'grep world /tmp/demo/a.txt'
run 'find /tmp/demo -name "*.txt"'

part "3. Permissions"
run 'chmod 640 /tmp/demo/a.txt && ls -l /tmp/demo/a.txt'
run 'chmod 755 /tmp/demo/sub && ls -ld /tmp/demo/sub'
run 'chmod u+x /tmp/demo/a.txt && ls -l /tmp/demo/a.txt && chmod 640 /tmp/demo/a.txt'
adduser -D mike 2>/dev/null
run 'su mike -c "cat /tmp/demo/a.txt"'

part "4. Processes"
sleep 300 &
SLEEP_PID=$!
run 'ps -o pid,ppid,user,args | cut -c1-60'
run "kill $SLEEP_PID && sleep 0.2 && ps -o pid,args | cut -c1-40"
run 'tr "\0" " " < /proc/1/cmdline | cut -c1-60; echo'

part "5. Pipes and redirection"
run 'ls /etc | wc -l'
run 'grep -c root /etc/passwd'
run 'grep nosuchthing /etc/passwd'
run 'ls /nope 2>/dev/null'
run 'ls /nope > /tmp/out.txt 2>&1; cat /tmp/out.txt'

part "6. Environment variables and PATH"
run 'echo $PATH'
run 'which ls'
run 'GREETING=hi; sh -c "echo child without export sees: [\$GREETING]"'
run 'export GREETING=hi; sh -c "echo child with export sees: [\$GREETING]"'

part "7. Packages (apk)"
run 'apk info 2>/dev/null | wc -l'
run 'apk info 2>/dev/null | head -5'

part "8. Kernel: the container shares the host's"
run 'uname -r'
