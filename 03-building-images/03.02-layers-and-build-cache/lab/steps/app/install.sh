#!/bin/sh
# A pretend dependency installer. It's slow on purpose (5 seconds), like a real
# npm install, pip install or apt-get install would be.
set -e
echo "installing $(grep -c . deps.txt) dependencies..."
sleep 5
mkdir -p /deps
cp deps.txt /deps/installed.txt
echo "done"
