// A tiny API for lesson 06.01: counts requests in a file on a volume.
package main

import (
	"fmt"
	"log"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
)

var mu sync.Mutex

func next() int {
	mu.Lock()
	defer mu.Unlock()
	b, _ := os.ReadFile("/data/count")
	n, _ := strconv.Atoi(strings.TrimSpace(string(b)))
	n++
	_ = os.WriteFile("/data/count", []byte(strconv.Itoa(n)), 0o644)
	return n
}

func main() {
	host, _ := os.Hostname()
	greeting := os.Getenv("GREETING")
	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		log.Printf("GET %s", r.URL.Path)
		fmt.Fprintf(w, "%s | served by %s | request #%d\n", greeting, host, next())
	})
	log.Println("api listening on :8080")
	log.Fatal(http.ListenAndServe(":8080", nil))
}
