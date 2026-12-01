// roll-app: answers with its version; version "broken" never becomes ready.
package main

import (
	"fmt"
	"log"
	"net/http"
	"os"
)

var version = "v1"

func main() {
	host, _ := os.Hostname()
	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintf(w, "roll-app %s | pod %s\n", version, host)
	})
	http.HandleFunc("/healthz", func(w http.ResponseWriter, r *http.Request) {
		if version == "broken" {
			http.Error(w, "not ready", http.StatusServiceUnavailable)
			return
		}
		fmt.Fprintln(w, "ok")
	})
	log.Printf("roll-app %s listening on :8080", version)
	log.Fatal(http.ListenAndServe(":8080", nil))
}
