#!/usr/bin/env bash

# Go to the root of the repo
cd "$(git rev-parse --show-toplevel)" || return

# Running sandbox node & client
shopt -s expand_aliases
sb_node() {
    ./src/bin_node/octez-sandboxed-node.sh 1 --connections 0
}

sb_client() {
   eval ./src/bin_client/octez-init-sandboxed-client.sh 1
}

sb_bake() {
    octez-client bake for --minimal-timestamp
}

# Setup l1

# FIXME: generate staker account
# print secret key
# fund with 20kXTZ

# This command to setup the node
# sb_node

# This command to setup the client
# sb_client 
