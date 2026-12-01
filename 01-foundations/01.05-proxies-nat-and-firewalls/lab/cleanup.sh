#!/usr/bin/env bash
# Removes only what lab.sh created: pnf-* containers, the pnf-lan/pnf-wan/pnf-pub networks and the pnf-router image.
# Base images are removed only if lab.sh pulled them (.pulled-* markers). Never prunes.
cd "$(dirname "$0")"
docker rm -f pnf-router pnf-proxy pnf-app pnf-client pnf-web pnf-ext pnf-pub >/dev/null 2>&1
docker network rm pnf-lan pnf-wan pnf-pub >/dev/null 2>&1
[ "${1:-}" = "--keep-image" ] && exit 0
docker rmi pnf-router >/dev/null 2>&1 && echo "removed image pnf-router (built by the lab)"
[ -f .pulled-nginx ]  && docker rmi nginx:alpine  >/dev/null 2>&1 && rm -f .pulled-nginx  && echo "removed nginx:alpine (pulled by the lab)"
[ -f .pulled-alpine ] && docker rmi alpine:latest >/dev/null 2>&1 && rm -f .pulled-alpine && echo "removed alpine (pulled by the lab)"
rm -f results.txt
echo "left: containers=$(docker ps -aq --filter name=^pnf- | wc -l) networks=$(docker network ls -q --filter name=^pnf- | wc -l) images=$(docker images -q pnf-router | wc -l)"
