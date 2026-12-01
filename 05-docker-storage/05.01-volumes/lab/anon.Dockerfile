# An image that declares a VOLUME, like many database images do.
FROM alpine:latest
VOLUME /cache
CMD ["sh", "-c", "echo cached-by-$HOSTNAME > /cache/entry.txt; sleep 600"]
