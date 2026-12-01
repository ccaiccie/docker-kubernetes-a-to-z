# A tiny read-only firewall inspection tool: alpine + the iptables package.
FROM alpine:latest
RUN apk add --no-cache iptables
ENTRYPOINT ["iptables"]
