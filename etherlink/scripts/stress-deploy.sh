#!/bin/bash
# SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>
#
# SPDX-License-Identifier: MIT


if [ "$#" -ne 4 ]; then
    echo "Usage: $0 <NUMBER-DEPLOY> <PRIVATE-KEY> <RPC-URL> <BLOCK_TIME>"
    exit 1
fi
code_size=49152
big_contract() {
    result="616000600c6000396160006000f3"
    length=$(($(expr length "$result") / 2))
    n=$((code_size - length))
    for ((i=1; i<=$n; i++))
    do
        result+="fe"
    done
    echo "$result"
}

n=$1
pk=$2
network=$3
code=$(big_contract)
block_time=$4

deploy_contract() {
    cast send --async --legacy --gas-price 1000000000000 --rpc-url $network --private-key $pk --gas-limit 6000000 --create $code
}

receipt_tx() {
    cast receipt -j $1 --rpc-url $network
}

nb_success=0
nb_fail=0
deployments=()
failed_deployments=()
for ((i=1; i<=$n; i++))
do
    tx_hash=$(deploy_contract)
    deployments+=("$tx_hash")
done

sleep $block_time

for ((i=0; i<$n; i++))
do
    tx_hash=${deployments[i]}
    result=$(receipt_tx "$tx_hash")
    status=$(echo "$result" | jq -r '.status')
    if [ $status = "0x1" ]; then
        echo "Sucess: $tx_hash"
        ((nb_success++))
    else
        echo "Failure: $tx_hash"
	failed_deployments+=("$tx_hash")
        ((nb_fail++))
    fi
done
echo "Number of success: $nb_success"

echo "Number of failure: $nb_fail"


if [ "$nb_fail" -gt 0 ]; then
    echo "List of failed deployments:"
    printf '%s\n' "${failed_deployments[@]}"
fi
