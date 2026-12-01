#!/bin/sh
# Runs INSIDE the nx-server container. No web server software: HTTP responses are hand-written text.
http() { # port status body
  while true; do
    printf 'HTTP/1.1 %s\r\nContent-Type: text/plain\r\nContent-Length: %s\r\nConnection: close\r\n\r\n%s\n' \
      "$2" "$(( ${#3} + 1 ))" "$3" | nc -l -p "$1" >/dev/null
  done
}
http 8080 "200 OK" "hello" &
http 8081 "404 Not Found" "not found" &
exec nc -lk -p 9000 -e echo pong-from-tcp
