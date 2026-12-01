// A tiny web server for lesson 03.03. Standard library only, so the build needs no downloads.
package main

import (
	"fmt"
	"log"
	"net/http"
	"os"
	"runtime"
	"time"
)

func exists(path string) string {
	if _, err := os.Stat(path); err != nil {
		return "missing"
	}
	return "present"
}

func info() string {
	tz := "ok"
	if _, err := time.LoadLocation("Europe/Berlin"); err != nil {
		tz = "missing"
	}
	return fmt.Sprintf("hello from %s, uid=%d, ca_certificates=%s, etc_passwd=%s, tzdata=%s, tmp=%s\n",
		runtime.Version(), os.Getuid(),
		exists("/etc/ssl/certs/ca-certificates.crt"), exists("/etc/passwd"), tz, exists("/tmp"))
}

func main() {
	if len(os.Args) > 1 && os.Args[1] == "info" {
		fmt.Print(info())
		return
	}
	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, info()) })
	http.HandleFunc("/healthz", func(w http.ResponseWriter, r *http.Request) { fmt.Fprintln(w, "ok") })
	log.Println("listening on :8080")
	log.Fatal(http.ListenAndServe(":8080", nil))
}
