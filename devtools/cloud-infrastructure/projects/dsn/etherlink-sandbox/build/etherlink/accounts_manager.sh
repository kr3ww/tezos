#!/bin/sh

# SPDX-FileCopyrightText: 2023 Baking Bad <hello@bakingbad.dev>
# SPDX-FileCopyrightText: 2024 TriliTech  <contact@trili.tech>
#
# SPDX-License-Identifier: MIT


SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
OCTEZ_DIR="$(realpath $SCRIPT_DIR/../../../../../../../)"
export TEZOS_CLIENT_DIR=$(realpath ${TEZOS_CLIENT_DIR:-"$SCRIPT_DIR/../../.tezos-client"})

export OCTEZ_CLIENT="$OCTEZ_DIR/octez-client"

set -e
set -x

endpoint=$NODE_URI
faucet="https://faucet.$NETWORK.teztnets.com"

if [ -z "$NODE_URI" ]; then
    if [ -z "$NETWORK" ]; then
        echo "NETWORK is not set"
        exit 1
    fi
    #endpoint="https://rpc.$NETWORK.teztnets.xyz"
    #endpoint="https://$NETWORK.ecadinfra.com"
    endpoint="https://rpc.tzkt.io/$NETWORK"
fi

command=$1
shift 1

generate_keys() {
    set +e
    gen_operator_output=$($OCTEZ_CIENT --endpoint "$endpoint" gen keys "operator" 2>&1)
    operator_address=$($OCTEZ_CLIENT --endpoint "$endpoint" show address "operator" 2>&1 | grep Hash | grep -oE "tz.*")
    gen_sequencer_output=$($OCTEZ_CLIENT --endpoint "$endpoint" gen keys "sequencer" 2>&1)
    sequencer_address=$($OCTEZ_CLIENT --endpoint "$endpoint" show address "sequencer" 2>&1 | grep Hash | grep -oE "tz.*")
    if [ -n $operator_address ]; then
        echo "The address for the rollup operator (operator) is $operator_address: Top it up on $faucet"
    else
        echo "Could not generate an address for the rollup operator"
        echo "The command failed with the following output:"
        echo "$gen_operator_output"
    fi
    echo ""
    if [ -n $sequencer_address ]; then
        echo "The address for the sequencer operator (sequencer) is $sequencer_address: Top it up on $faucet"
    else
        echo "Could not generate an address for the sequencer operator"
        echo "The command failed with the following output:"
        echo "$gen_sequencer_output"
    fi
    set -e
}

accounts_info() {
    echo "Rollup node operator"
    $OCTEZ_CLIENT --endpoint "$endpoint" show address "operator"
    $OCTEZ_CLIENT --endpoint "$endpoint" get balance for "operator"
    echo "Top up the balance on $faucet"
    echo "sequencer operator" 
    $OCTEZ_CLIENT --endpoint "$endpoint" show address "sequencer"
    $OCTEZ_CLIENT --endpoint "$endpoint" get balance for "sequencer"
    echo "Top up the balance on $faucet" 
}

reveal_secret_keys() {
    rollup_operator_sk=$($OCTEZ_CLIENT --endpoint "$endpoint" show address "operator" -S 2>&1 | grep "Secret Key: " | grep -oE "unencrypted.*")
    sequencer_sk=$($OCTEZ_CLIENT --endpoint "$endpoint" show address "sequencer" -S 2>&1 | grep "Secret Key: " | grep -oE "unencrypted.*")
    echo "Rollup node operator: $rollup_operator_sk"
    echo "Sequencer operator: $sequencer_sk"
}

fund_accounts() {
    set +e
    
    operator_amount=$1
    sequencer_amount=$2
    operator_address=$($OCTEZ_CLIENT --endpoint "$endpoint" show address "operator" 2>&1 | grep Hash | grep -oE "tz.*")
    npx @tacoinfra/get-tez "$operator_address" --amount "$operator_amount" --network $NETWORK
    sequencer_address=$($OCTEZ_CLIENT --endpoint "$endpoint" show address "sequencer" 2>&1 | grep Hash | grep -oE "tz.*")
    npx @tacoinfra/get-tez "$sequencer_address" --amount "$sequencer_amount" --network $NETWORK
    set -e
}

case $command in
    generate_keys)
        generate_keys
        ;;
    accounts_info)
        accounts_info
        ;;
    fund_accounts)
        fund_accounts $@
        ;;
    reveal_secret_keys)
        reveal_secret_keys
        ;; 
    *)
        cat <<EOF
Available commands:

Commands:
  - accounts_info
  - generate_keys
  - fund_accounts
  - reveal_secret_keys

EOF
        ;;
esac
