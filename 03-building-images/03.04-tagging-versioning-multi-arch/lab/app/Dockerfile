# Cross-compiling multi-platform Dockerfile.
# The build stage always runs on the builder's own platform ($BUILDPLATFORM),
# and Go compiles for the requested target ($TARGETOS/$TARGETARCH). No emulation needed.
FROM --platform=$BUILDPLATFORM golang:alpine AS build
ARG BUILDPLATFORM TARGETOS TARGETARCH
ARG VERSION=dev
WORKDIR /src
COPY go.mod main.go ./
RUN echo "building on $BUILDPLATFORM for $TARGETOS/$TARGETARCH" && \
    CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH \
    go build -trimpath -ldflags="-s -w -X main.version=$VERSION" -o /out/version .

FROM gcr.io/distroless/static-debian13:nonroot
ARG VERSION=dev
ARG REVISION=unknown
ARG CREATED=unknown
LABEL org.opencontainers.image.version=$VERSION \
      org.opencontainers.image.revision=$REVISION \
      org.opencontainers.image.created=$CREATED \
      org.opencontainers.image.title="tvm-version"
COPY --from=build /out/version /version
ENTRYPOINT ["/version"]
