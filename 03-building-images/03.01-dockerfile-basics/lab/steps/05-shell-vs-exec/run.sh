#!/bin/sh
# A tiny "app" that shuts down cleanly when it receives SIGTERM.
trap 'echo "got SIGTERM, shutting down cleanly"; exit 0' TERM
echo "app started as PID $$"
while true; do sleep 1; done
