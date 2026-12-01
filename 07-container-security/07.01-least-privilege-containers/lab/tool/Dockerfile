FROM golang:alpine AS build
WORKDIR /src
COPY go.mod main.go ./
RUN CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/lp .

FROM alpine:latest
COPY --from=build /out/lp /usr/local/bin/lp
# A deliberately dangerous copy: owned by root with the setuid bit set.
RUN cp /usr/local/bin/lp /usr/local/bin/lp-suid && chmod 4755 /usr/local/bin/lp-suid \
 && echo "secret owned by uid 1000" > /home/secret.txt && chown 1000:1000 /home/secret.txt && chmod 600 /home/secret.txt \
 && touch /home/owned-by-root
