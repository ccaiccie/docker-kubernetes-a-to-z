#!/usr/bin/env bash
# Removes the whole lab. Nothing keeps running afterwards.
set -euo pipefail
cd "$(dirname "$0")"
kind delete cluster --name gwlab
rm -rf certs
kind get clusters
