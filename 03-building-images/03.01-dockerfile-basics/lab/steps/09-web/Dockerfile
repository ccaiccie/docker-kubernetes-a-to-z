# nginx:alpine already has ENTRYPOINT, CMD, EXPOSE 80 and STOPSIGNAL SIGQUIT.
FROM nginx:alpine
LABEL org.opencontainers.image.title="dfb-web" lesson="03.01"
COPY site/ /usr/share/nginx/html/
# Documentation only: EXPOSE does not publish anything.
EXPOSE 80
