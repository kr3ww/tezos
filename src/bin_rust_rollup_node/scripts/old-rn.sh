#!/usr/bin/env bash

CURR_DIR=$PWD

ROOTDIR=$(
  if command -v git >/dev/null 2>&1; then
    git rev-parse --show-toplevel
  elif command -v jj >/dev/null 2>&1; then
    jj root
  fi
)
cd "$ROOTDIR" || exit

eval `"$ROOTDIR"/src/bin_client/octez-init-sandboxed-client.sh 1`

cd "$CURR_DIR" || exit

# Run old rollup node

pwd

$(../../octez-smart-rollup-node -d $(dirname $(dirname $(which octez-client))) --endpoint http://127.0.0.1:18731 run operator for sr1KVtDVo3S6HBhA3WvfhqhtWAWVSqgUvhyJ with operators bootstrap2 --log-kernel-debug)

cd "$CURR_DIR" || exit
