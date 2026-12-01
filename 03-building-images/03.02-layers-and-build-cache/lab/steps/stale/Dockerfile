FROM alpine:latest
# The cache key is the instruction text, not its result. Once cached, this
# timestamp never changes until the cache is invalidated or bypassed.
RUN date -u +%Y-%m-%dT%H:%M:%SZ > /stamp.txt
CMD ["cat", "/stamp.txt"]
