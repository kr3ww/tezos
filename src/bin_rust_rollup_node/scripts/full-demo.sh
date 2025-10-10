#!/usr/bin/env bash

ROOTDIR=$(
  if command -v git >/dev/null 2>&1; then
    git rev-parse --show-toplevel
  elif command -v jj >/dev/null 2>&1; then
    jj root
  fi
)

export SCORU_DATA_DIR="$ROOTDIR/src/bin_rust_rollup_node/data"
export TEZOS_CLIENT_DIR="$ROOTDIR/src/bin_rust_rollup_node/data"

# rm -rf "$HOME"/.tezos-client 
rm -rf "$HOME"/.tezos-smart-rollup-node 

echo ">> Starting Node ..."

# Setup node
make run-node 2>&1 ./logs/node.log &

# $(../bin_node/octez-sandboxed-node.sh 1 --connections 0 > ./logs/node.log 2> ./logs/node.log &)

sleep 3

echo ">>>>>>> Nod started !"

# Prep script 
# eval `"$ROOTDIR"/src/bin_client/octez-init-sandboxed-client.sh 1`

# Activate alpha

make run-activate 2>&1 ./logs/general.log
# sleep 2

# octez-activate-alpha

# octez-client bake for --minimal-timestamp

# Originate

make run-originate 2>&1 ./logs/general.log

# RAW_OUT=$(octez-client --wait none originate smart rollup rollup from bootstrap1 of kind riscv of type string with kernel kernel:assets/jstz:0ee345890aa9a3e992bb8118800b282b125d28ce196558f33f344f302bcb80d7 --burn-cap 9999999)

# octez-client bake for --minimal-timestamp

# echo "$RAW_OUT"

# SR_ADDRESS=$(echo "$RAW_OUT" | grep -oE 'sr1[a-zA-Z0-9]+' | head -n1)

# echo -e "\n===== Successfull origination! Rollup address is: $SR_ADDRESS =====\n"

# Run old rollup node

echo "Started old rollup node"

make run-old-rn 2>&1 ./logs/old-rn.log  & 

# bash ../../octez-smart-rollup-node -d $(dirname $(dirname $(which octez-client))) --endpoint http://127.0.0.1:18731 run operator for "$SR_ADDRESS" with operators bootstrap2 --log-kernel-debug > ./logs/old_rn.log 2> ./logs/old_rn.log &

# Run our rollup node
SR_ADDRESS=sr1KVtDVo3S6HBhA3WvfhqhtWAWVSqgUvhyJ make demo 2>&1 ./logs/rust_node.log &

# bash ./scripts/demo.sh > ./logs/rust_node.log 2> ./logs/rust_node.log &

# Run the baker to produce blocks

make run-baker 2>&1 ./logs/baker.log 

# while octez-client bake for --minimal-timestamp; do sleep 1; done

