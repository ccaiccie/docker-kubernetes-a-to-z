# MULTI-STAGE: build with the full Go toolchain, ship only the binary.

# ---- stage 1: build ----
FROM golang:alpine AS build
WORKDIR /src
COPY go.mod ./
COPY *.go ./
# CGO_ENABLED=0 gives a static binary that needs no C library.
# -trimpath and -ldflags "-s -w" drop local paths and debug symbols.
RUN --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 go build -o /out/server-debug . && \
    CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/server .

# ---- stage 2: test (only runs when you ask for it with --target test) ----
FROM build AS test
RUN --mount=type=cache,target=/root/.cache/go-build go test -v ./...

# ---- runtime option A: alpine ----
FROM alpine:latest AS runtime-alpine
COPY --from=build /out/server /app/server
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/app/server"]

# ---- runtime option B: scratch (an empty image) ----
FROM scratch AS runtime-scratch
COPY --from=build /out/server /app/server
USER 65532:65532
EXPOSE 8080
ENTRYPOINT ["/app/server"]

# ---- runtime option C: distroless static, non-root (the default target: last stage) ----
FROM gcr.io/distroless/static-debian13:nonroot AS runtime-distroless
COPY --from=build /out/server /app/server
EXPOSE 8080
ENTRYPOINT ["/app/server"]
