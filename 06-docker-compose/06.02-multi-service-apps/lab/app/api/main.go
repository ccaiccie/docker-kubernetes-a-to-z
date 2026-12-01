// The api for lesson 06.02: Postgres is the source of truth, Redis is a cache.
// Redis is spoken with a few lines of RESP so the only dependency is lib/pq.
package main

import (
	"bufio"
	"context"
	"database/sql"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"

	_ "github.com/lib/pq"
)

var (
	db        *sql.DB
	redisAddr = os.Getenv("REDIS_ADDR")
	errNil    = errors.New("key not found")
)

// redis sends one command and returns a simple, integer or bulk string reply.
func redis(args ...string) (string, error) {
	c, err := net.DialTimeout("tcp", redisAddr, time.Second)
	if err != nil {
		return "", err
	}
	defer c.Close()
	_ = c.SetDeadline(time.Now().Add(time.Second))
	var b strings.Builder
	fmt.Fprintf(&b, "*%d\r\n", len(args))
	for _, a := range args {
		fmt.Fprintf(&b, "$%d\r\n%s\r\n", len(a), a)
	}
	if _, err := io.WriteString(c, b.String()); err != nil {
		return "", err
	}
	r := bufio.NewReader(c)
	line, err := r.ReadString('\n')
	if err != nil {
		return "", err
	}
	line = strings.TrimRight(line, "\r\n")
	if line == "" {
		return "", errors.New("redis: empty reply")
	}
	switch line[0] {
	case '+', ':':
		return line[1:], nil
	case '-':
		return "", errors.New("redis: " + line[1:])
	case '$':
		n, _ := strconv.Atoi(line[1:])
		if n < 0 {
			return "", errNil
		}
		buf := make([]byte, n+2)
		if _, err := io.ReadFull(r, buf); err != nil {
			return "", err
		}
		return string(buf[:n]), nil
	}
	return "", fmt.Errorf("redis: unexpected reply %q", line)
}

// visits records one visit in Postgres and returns the total, using Redis as a cache.
func visits(host string) (int, string, error) {
	if _, err := db.Exec("INSERT INTO visits (served_by) VALUES ($1)", host); err != nil {
		return 0, "", err
	}
	if _, err := redis("GET", "ms:visits"); err == nil {
		v, err := redis("INCR", "ms:visits")
		if err == nil {
			n, _ := strconv.Atoi(v)
			return n, "hit", nil
		}
	} else if !errors.Is(err, errNil) {
		var n int
		err := db.QueryRow("SELECT count(*) FROM visits").Scan(&n)
		return n, "down", err
	}
	var n int
	if err := db.QueryRow("SELECT count(*) FROM visits").Scan(&n); err != nil {
		return 0, "", err
	}
	_, _ = redis("SET", "ms:visits", strconv.Itoa(n))
	return n, "miss", nil
}

func main() {
	host, _ := os.Hostname()
	pw, err := os.ReadFile(os.Getenv("DB_PASSWORD_FILE"))
	if err != nil {
		log.Fatalf("startup: cannot read the password file: %v", err)
	}
	dsn := fmt.Sprintf("host=%s user=%s dbname=%s password=%s sslmode=disable connect_timeout=2",
		os.Getenv("DB_HOST"), os.Getenv("DB_USER"), os.Getenv("DB_NAME"), strings.TrimSpace(string(pw)))
	db, _ = sql.Open("postgres", dsn)
	db.SetMaxOpenConns(5)
	// Deliberately no retry: if the database isn't ready, exit, so the lab can show the race.
	if _, err := db.Exec(`CREATE TABLE IF NOT EXISTS visits (
		id serial PRIMARY KEY, at timestamptz NOT NULL DEFAULT now(), served_by text NOT NULL)`); err != nil {
		log.Fatalf("startup: cannot reach database: %v", err)
	}
	log.Println("startup: database ready, table visits exists")

	http.HandleFunc("/healthz", func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), time.Second)
		defer cancel()
		if err := db.PingContext(ctx); err != nil {
			http.Error(w, "database unreachable", http.StatusServiceUnavailable)
			return
		}
		fmt.Fprintln(w, "ok")
	})
	http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		n, cache, err := visits(host)
		if err != nil {
			log.Printf("GET %s -> 503: %v", r.URL.Path, err)
			http.Error(w, "database unavailable", http.StatusServiceUnavailable)
			return
		}
		log.Printf("GET %s -> visits=%d cache=%s", r.URL.Path, n, cache)
		fmt.Fprintf(w, "%s | visits=%d (cache %s) | served by %s\n", os.Getenv("APP_NAME"), n, cache, host)
	})
	log.Println("api listening on :8080")
	log.Fatal(http.ListenAndServe(":8080", nil))
}
