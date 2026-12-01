#!/usr/bin/env bash
# The tour container used --rm, so it is already gone. Removes alpine only if the lab pulled it.
cd "$(dirname "$0")"
docker rm -f lx-tour >/dev/null 2>&1
[ -f .pulled-alpine ] && docker rmi alpine >/dev/null 2>&1 && rm -f .pulled-alpine && echo "removed alpine (pulled by the lab)"
echo "lab containers left: $(docker ps -aq --filter name=^lx- | wc -l)"
