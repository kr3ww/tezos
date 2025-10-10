#!/usr/bin/env bash

# Assumes the environment is populated with the required aliases from prep_sandbox_cmd.sh

ROOTDIR=$(
  if command -v jj >/dev/null 2>&1; then
    jj root
  elif command -v git >/dev/null 2>&1; then
    git rev-parse --show-toplevel
  fi
)

eval `"$ROOTDIR"/src/bin_client/octez-init-sandboxed-client.sh 1`

# Do origination

RAW_OUT=$(octez-client --wait none originate smart rollup rollup from bootstrap1 of kind riscv of type string with kernel kernel:assets/jstz:0ee345890aa9a3e992bb8118800b282b125d28ce196558f33f344f302bcb80d7 --burn-cap 9999999)

octez-client bake for --minimal-timestamp

echo "$RAW_OUT"

SR_ADDRESS=$(echo "$RAW_OUT" | grep -oE 'sr1[a-zA-Z0-9]+' | head -n1)

echo -e "\n===== Successfull origination! Rollup address is: $SR_ADDRESS =====\n"
