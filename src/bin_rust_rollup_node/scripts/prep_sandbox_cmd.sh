#!/usr/bin/env bash

ROOTDIR=$(
  if command -v jj >/dev/null 2>&1; then
    jj root
  elif command -v git >/dev/null 2>&1; then
    git rev-parse --show-toplevel
  fi
)

# Running sandbox node & client
sb_node() {
    "$ROOTDIR"/src/bin_node/octez-sandboxed-node.sh 1 --connections 0
}

sb_client() {
   eval `"$ROOTDIR"/src/bin_client/octez-init-sandboxed-client.sh 1`
}

sb_bake() {
    octez-client bake for --minimal-timestamp
}

eval `"$ROOTDIR"/src/bin_client/octez-init-sandboxed-client.sh 1`

# cd "$CURR_DIR" || exit

# Setup l1

# FIXME: generate staker account
# print secret key
# fund with 20kXTZ

# This command to setup the node
# sb_node

# This command to setup the client
# sb_client 
