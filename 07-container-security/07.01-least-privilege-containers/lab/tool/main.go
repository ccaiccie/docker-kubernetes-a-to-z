// lp: a small probe for lesson 07.01. Subcommands:
//   who     print uid, euid, effective capabilities, seccomp mode and no_new_privs
//   keyctl  call the keyctl syscall (blocked by Docker's default seccomp profile)
//   chown   try to chown a file to another user (needs CAP_CHOWN)
//   spawn N start N "sleep 30" child processes and report how many started
//   web     serve HTTP on :8080
package main

import (
	"bufio"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"syscall"
)

var capNames = []string{"CHOWN", "DAC_OVERRIDE", "DAC_READ_SEARCH", "FOWNER", "FSETID", "KILL", "SETGID", "SETUID",
	"SETPCAP", "LINUX_IMMUTABLE", "NET_BIND_SERVICE", "NET_BROADCAST", "NET_ADMIN", "NET_RAW", "IPC_LOCK", "IPC_OWNER",
	"SYS_MODULE", "SYS_RAWIO", "SYS_CHROOT", "SYS_PTRACE", "SYS_PACCT", "SYS_ADMIN", "SYS_BOOT", "SYS_NICE",
	"SYS_RESOURCE", "SYS_TIME", "SYS_TTY_CONFIG", "MKNOD", "LEASE", "AUDIT_WRITE", "AUDIT_CONTROL", "SETFCAP",
	"MAC_OVERRIDE", "MAC_ADMIN", "SYSLOG", "WAKE_ALARM", "BLOCK_SUSPEND", "AUDIT_READ", "PERFMON", "BPF", "CHECKPOINT_RESTORE"}

func status() map[string]string {
	m := map[string]string{}
	f, err := os.Open("/proc/self/status")
	if err != nil {
		return m
	}
	defer f.Close()
	s := bufio.NewScanner(f)
	for s.Scan() {
		if k, v, ok := strings.Cut(s.Text(), ":"); ok {
			m[k] = strings.TrimSpace(v)
		}
	}
	return m
}

func caps(hex string) []string {
	v, _ := strconv.ParseUint(hex, 16, 64)
	var out []string
	for i, n := range capNames {
		if v&(1<<uint(i)) != 0 {
			out = append(out, n)
		}
	}
	return out
}

func errorsUnwrap(err error) error {
	if pe, ok := err.(*os.PathError); ok {
		return pe.Err
	}
	if se, ok := err.(*os.SyscallError); ok {
		return se.Err
	}
	return err
}

func main() {
	if len(os.Args) < 2 {
		fmt.Println("usage: lp who|keyctl|chown FILE|web")
		os.Exit(2)
	}
	switch os.Args[1] {
	case "who":
		st := status()
		c := caps(st["CapEff"])
		fmt.Printf("uid=%d euid=%d caps=%d [%s] seccomp=%s no_new_privs=%s\n", os.Getuid(), os.Geteuid(),
			len(c), strings.Join(c, ","), st["Seccomp"], st["NoNewPrivs"])
	case "keyctl":
		// keyctl(KEYCTL_GET_KEYRING_ID, KEY_SPEC_SESSION_KEYRING, 1)
		r, _, e := syscall.Syscall(syscall.SYS_KEYCTL, 0, ^uintptr(2), 1)
		if e != 0 {
			fmt.Printf("keyctl: blocked (%v)\n", e)
			os.Exit(1)
		}
		fmt.Printf("keyctl: allowed (keyring %d)\n", int32(r))
	case "chown":
		if err := os.Chown(os.Args[2], 1234, 1234); err != nil {
			fmt.Printf("chown: %v\n", err.(*os.PathError).Err)
			os.Exit(1)
		}
		fmt.Println("chown: ok")
	case "spawn":
		n, _ := strconv.Atoi(os.Args[2])
		var started []*exec.Cmd
		failed := 0
		var firstErr error
		for i := 0; i < n; i++ {
			c := exec.Command("sleep", "30")
			if err := c.Start(); err != nil {
				failed++
				if firstErr == nil {
					firstErr = err
				}
				continue
			}
			started = append(started, c)
		}
		for _, c := range started {
			_ = c.Process.Kill()
			_ = c.Wait()
		}
		if firstErr != nil {
			fmt.Printf("started=%d failed=%d first error: %v\n", len(started), failed, errorsUnwrap(firstErr))
		} else {
			fmt.Printf("started=%d failed=%d\n", len(started), failed)
		}
	case "web":
		host, _ := os.Hostname()
		http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
			fmt.Fprintf(w, "hardened app | uid %d | served by %s\n", os.Geteuid(), host)
		})
		fmt.Println("listening on :8080")
		if err := http.ListenAndServe(":8080", nil); err != nil {
			fmt.Println(err)
			os.Exit(1)
		}
	}
}
