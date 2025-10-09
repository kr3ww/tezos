#!/usr/bin/env bash

# Assumes the rollup is already originated

COMMITER_SK="edsk39qAm1fiMjgmPkw1EgQYkMzkJezLNewd7PLNHTkr6w9XA2zdfo"

echo "SR_ADDRESS=$SR_ADDRESS"

# Run the rust-based rollup node
./rust-rollup-node -a "$SR_ADDRESS" -o "$COMMITER_SK"
