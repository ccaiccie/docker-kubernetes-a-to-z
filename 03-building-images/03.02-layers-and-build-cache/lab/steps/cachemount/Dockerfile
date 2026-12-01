FROM alpine:latest
ARG CACHE_ID=lbc-demo
COPY deps.txt /tmp/deps.txt
# A cache mount survives between builds even when this layer is rebuilt.
# The "download" is slow only when the cache is empty.
RUN --mount=type=cache,id=${CACHE_ID},target=/var/cache/pkgs \
    if [ -f /var/cache/pkgs/downloaded ]; then echo "cache hit: nothing to download"; \
    else echo "cache empty: downloading..."; sleep 5; touch /var/cache/pkgs/downloaded; fi; \
    cp /tmp/deps.txt /installed.txt
CMD ["cat", "/installed.txt"]
