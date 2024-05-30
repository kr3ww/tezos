#!/bin/sh

# SPDX-FileCopyrightText: 2023 Baking Bad <hello@bakingbad.dev>
# SPDX-FileCopyrightText: 2024 TriliTech  <contact@trili.tech>
#
# SPDX-License-Identifier: MIT


SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ENV_DIR=${ENV_DIR:-"$(realpath $SCRIPT_DIR/../../envs)"}
OCTEZ_DIR="$(realpath $SCRIPT_DIR/../../tezos)"
TMP_DIR="$(realpath $SCRIPT_DIR/../../tmp)"

NETWORK=${NETWORK:-ghostnet}
. ${ENV_DIR}/etherlink-${NETWORK}.env
NETWORK=$(echo "$NETWORK" | tr '[:upper:]' '[:lower:]')

endpoint="https://snapshots.eu.tzinit.org/${NETWORK}/rolling"

export TEZOS_NODE_DIR=${TEZOS_NODE_DIR:-$(realpath "$SCRIPT_DIR/../../.tezos-node")}

echo $TEZOS_NODE_DIR

export OCTEZ_NODE="$OCTEZ_DIR/octez-node"

mkdir -p "${TMP_DIR}" || true
wget -O "${TMP_DIR}/${NETWORK}-snapshot" "$endpoint"
$OCTEZ_NODE config init --data-dir "$TEZOS_NODE_DIR" --network "$NETWORK"
$OCTEZ_NODE snapshot import "${TMP_DIR}/${NETWORK}-snapshot"
rm -rf "${TMP_DIR}"
