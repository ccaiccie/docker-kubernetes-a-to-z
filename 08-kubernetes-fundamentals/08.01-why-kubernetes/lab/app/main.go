// why-app: answers with its version, pod name and node, so you can see where requests land.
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
	node := os.Getenv("NODE_NAME")
	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintf(w, "why-app %s | pod %s | node %s\n", version, host, node)
	})
	http.HandleFunc("/healthz", func(w http.ResponseWriter, r *http.Request) { fmt.Fprintln(w, "ok") })
	// /crash simulates a bug that kills the process.
	http.HandleFunc("/crash", func(w http.ResponseWriter, r *http.Request) { log.Println("crashing on purpose"); os.Exit(1) })
	log.Printf("why-app %s listening on :8080", version)
	log.Fatal(http.ListenAndServe(":8080", nil))
}
