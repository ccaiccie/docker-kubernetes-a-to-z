#!/usr/bin/env bash
# Removes only the lab's containers and network (and images only if the lab pulled them). Never prunes.
cd "$(dirname "$0")"
docker rm -f lb-b1 lb-b2 lb-b3 lb-proxy >/dev/null 2>&1; docker network rm lb-net >/dev/null 2>&1
[ -f .pulled-nginx ] && docker rmi nginx:alpine >/dev/null 2>&1 && rm -f .pulled-nginx && echo "removed nginx:alpine (pulled by the lab)"
[ -f .pulled-alpine ] && docker rmi alpine >/dev/null 2>&1 && rm -f .pulled-alpine && echo "removed alpine (pulled by the lab)"
rm -f results.txt conf/lb.conf
echo "left: containers=$(docker ps -aq --filter name=^lb- | wc -l) networks=$(docker network ls -q --filter name=^lb-net$ | wc -l)"
