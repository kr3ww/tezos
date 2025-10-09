#!/bin/bash

# Go to the root of the repo
cd "$(git rev-parse --show-toplevel)" || return

# Running sandbox node & client
shopt -s expand_aliases
alias sb_node="./src/bin_node/octez-sandboxed-node.sh 1 --connections 0"
alias sb_client='eval `./src/bin_client/octez-init-sandboxed-client.sh 1`'
alias sb_bake="octez-client bake for --minimal-timestamp"

# Setup l1
# sb_node &
sb_client 
