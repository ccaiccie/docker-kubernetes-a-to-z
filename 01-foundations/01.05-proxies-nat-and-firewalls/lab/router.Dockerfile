# A tiny Linux "router/firewall": Alpine + iptables. Rules apply only inside this container's network namespace.
FROM alpine:latest
RUN apk add --no-cache iptables
CMD ["sleep", "infinity"]
