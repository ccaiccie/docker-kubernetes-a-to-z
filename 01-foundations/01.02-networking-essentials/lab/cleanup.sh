#!/usr/bin/env bash
# Removes only nx-server and nx-net (and alpine only if the lab pulled it). Never prunes.
cd "$(dirname "$0")"
docker rm -f nx-server >/dev/null 2>&1; docker network rm nx-net >/dev/null 2>&1
[ -f .pulled-alpine ] && docker rmi alpine >/dev/null 2>&1 && rm -f .pulled-alpine && echo "removed alpine (pulled by the lab)"
echo "left: containers=$(docker ps -aq --filter name=^nx- | wc -l) networks=$(docker network ls -q --filter name=^nx-net$ | wc -l)"
