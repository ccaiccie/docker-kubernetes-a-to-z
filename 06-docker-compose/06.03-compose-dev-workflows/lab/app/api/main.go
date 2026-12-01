// The api for lesson 06.03: reports its version and log level.
package main

import (
	"fmt"
	"log"
	"net/http"
	"os"
)

const version = "v1"

func main() {
	host, _ := os.Hostname()
	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintf(w, "api %s | log level %s | served by %s\n", version, os.Getenv("LOG_LEVEL"), host)
	})
	log.Printf("api %s listening on :8080", version)
	log.Fatal(http.ListenAndServe(":8080", nil))
}
