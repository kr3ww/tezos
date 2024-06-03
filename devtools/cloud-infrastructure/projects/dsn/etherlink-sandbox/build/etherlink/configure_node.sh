#!/bin/sh

# SPDX-FileCopyrightText: 2023 Baking Bad <hello@bakingbad.dev>
# SPDX-FileCopyrightText: 2024 TriliTech  <contact@trili.tech>
#
# SPDX-License-Identifier: MIT



SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ENV_DIR=${ENV_DIR:-"$(realpath $SCRIPT_DIR/../../envs)"}
OCTEZ_DIR="$(realpath $SCRIPT_DIR/../../../../../../../)"
TMP_DIR="$(realpath $SCRIPT_DIR/../../tmp)"

BIN_DIR=${BIN_DIR:-$(realpath "$SCRIPT_DIR/../../bin")}
PACKAGE=${PACKAGE:-"evm_kernel"}
ROLLUP_NAME=${ROLLUP_NAME:-"evm_rollup"}


NETWORK=${NETWORK:-ghostnet}
. ${ENV_DIR}/etherlink-${NETWORK}.env
NETWORK=$(echo "$NETWORK" | tr '[:upper:]' '[:lower:]')

SNAPSHOT_ENDPOINT="https://snapshots.eu.tzinit.org/${NETWORK}/rolling"
NETWORK_ENDPOINT="https://${NETWORK}.ecadinfra.com"


export TEZOS_CLIENT_DIR=${TEZOS_NODE_DIR:-$(realpath "$SCRIPT_DIR/../../.tezos-client")}
export TEZOS_NODE_DIR=${TEZOS_NODE_DIR:-$(realpath "$SCRIPT_DIR/../../.tezos-node")}
export TEZOS_SMART_ROLLUP_DIR=${TEZOS_SMART_ROLLUP_DIR:-$(realpath "$SCRIPT_DIR/../../.tezos-smart-rollup-node")}
export TEZOS_EVM_OBSERVER_DIR=${TEZOS_EVM_OBSERVER_DIR:-$(realpath "$SCRIPT_DIR/../../.tezos-evm-observer-node")}
export TEZOS_EVM_SEQUENCER_DIR=${TEZOS_EVM_SEQUENCER_DIR:-$(realpath "$SCRIPT_DIR/../../.tezos-evm-sequencer-node")}

export TEZOS_SMART_ROLLUP_RPC_ADDR=${TEZOS_SMART_ROLLUP_RPC_ADDR:-"127.0.0.1"}
export TEZOS_SMART_ROLLUP_RPC_PORT=${TEZOS_SMART_ROLLUP_RPC_PORT:-"8932"}

export OCTEZ_CLIENT="$OCTEZ_DIR/octez-client"
export OCTEZ_NODE="$OCTEZ_DIR/octez-node"
export OCTEZ_SMART_ROLLUP_NODE="$OCTEZ_DIR/octez-smart-rollup-node"
export OCTEZ_EVM_NODE="$OCTEZ_DIR/octez-evm-node"

set -x

configure_node() {
   echo "Configuring node at $TEZOS_NODE_DIR"
   if [ -f "$TEZOS_NODE_DIR/config.json" ]; then
       echo "Found existing octez node config"
   else
       echo "Configuring octez node for ${NETWORK}"
       mkdir -p "${TMP_DIR}" || true
       wget -O "${TMP_DIR}/${NETWORK}-snapshot" "$SNAPSHOT_ENDPOINT"
       $OCTEZ_NODE config init --data-dir "$TEZOS_NODE_DIR" --network "$NETWORK"
       $OCTEZ_NODE snapshot import "${TMP_DIR}/${NETWORK}-snapshot"
       rm -rf "${TMP_DIR}"
  fi
}

deploy_rollup() {
    echo "Configuring smart rollup node at $TEZOS_SMART_ROLLUP_DIR"
    if [ -f "$TEZOS_SMART_ROLLUP_DIR/config.json" ]; then
        echo "Found existing rollup config"
        if [ "$1" == "--force" ]; then
            echo "Overriding with new kernel"
            rm -rf "$TEZOS_SMART_ROLLUP_DIR/*"
            octez-client --endpoint "$NETWORK_ENDPOINT" forget all smart rollups --force
        fi
    else
        echo "Deploying new rollup and configuring smart rollup node"
        echo "The kernel at location ${BIN_DIR}/${PACKAGE}_installer.wasm will be used."

        mkdir -p "$TEZOS_SMART_ROLLUP_DIR" || true

        if [ ! -f "${BIN_DIR}/${PACKAGE}_installer.wasm" ]; then
            echo "Kernel not found"
            exit 1
        fi

        KERNEL="$(xxd -p "${BIN_DIR}/${PACKAGE}_installer.wasm" | tr -d '\n')"
        $OCTEZ_CLIENT --base-dir "$TEZOS_CLIENT_DIR" --endpoint "$NETWORK_ENDPOINT" originate smart rollup "$ROLLUP_NAME" from operator of kind wasm_2_0_0 of type "(or (or (pair bytes (ticket (pair nat (option bytes)))) bytes) bytes)" with kernel "$KERNEL" --burn-cap 999 --force | tee originate.out
        OPERATOR_ADDRESS=$($OCTEZ_CLIENT --base-dir "$TEZOS_CLIENT_DIR" --endpoint "$NETWORK_ENDPOINT" show address "operator" 2>&1 | grep Hash | grep -oE "tz.*")
        $OCTEZ_SMART_ROLLUP_NODE --base-dir "$TEZOS_CLIENT_DIR" init operator config for "$ROLLUP_NAME" with operators "$OPERATOR_ADDRESS" --data-dir "$TEZOS_SMART_ROLLUP_DIR" --rpc-addr "${TEZOS_SMART_ROLLUP_RPC_ADDR}" --rpc-port "${TEZOS_SMART_ROLLUP_RPC_PORT}"
    fi
}

configure_sequencer() {
  echo "Configuring sequencer"

  SEQUENCER_SK=$($OCTEZ_CLIENT --endpoint "$NETWORK_ENDPOINT" show address "sequencer" -S 2>&1 | grep "Secret Key: " | grep -oE "unencrypted.*")

  mkdir -p "${TEZOS_EVM_SEQUENCER_DIR}" || true
  cp -R "${BIN_DIR}/wasm_2_0_0" "${TEZOS_EVM_SEQUENCER_DIR}/"
  cp "${BIN_DIR}/${PACKAGE}_installer.wasm" "${TEZOS_EVM_SEQUENCER_DIR}/evm_installer.wasm"
  $OCTEZ_EVM_NODE init config --devmode -K --verbose --data-dir "$TEZOS_EVM_SEQUENCER_DIR" --sequencer-key "${SEQUENCER_SK}" --rollup-node-endpoint "http://${TEZOS_SMART_ROLLUP_RPC_ADDR}:${TEZOS_SMART_ROLLUP_RPC_PORT}"
}


# Step 1: Configure octez node
configure_node

# Step 2: Deploy new rollup if it has not been deployed already, or if --force has been specified
deploy_rollup $@
mkdir "${TEZOS_SMART_ROLLUP_DIR}/wasm_2_0_0" || true
cp -R "${BIN_DIR}/wasm_2_0_0" "${TEZOS_SMART_ROLLUP_DIR}/"

# Step 3: Configure the sequencer
configure_sequencer $1
