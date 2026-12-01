FROM alpine:latest
# Create an unprivileged user with a fixed UID, then switch to it.
RUN adduser -D -u 10001 app
WORKDIR /home/app
USER app
CMD ["sh", "-c", "id; touch /home/app/ok && echo 'write to /home/app: ok'; touch /etc/test 2>&1 || true"]
