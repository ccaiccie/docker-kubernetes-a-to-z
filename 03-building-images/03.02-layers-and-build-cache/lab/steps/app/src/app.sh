#!/bin/sh
echo "app version $(cat /app/src/version.txt), $(grep -c . /deps/installed.txt) dependencies installed"
