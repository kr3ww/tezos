#!/bin/bash
# SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>
#
# SPDX-License-Identifier: MIT


if [ "$#" -ne 4 ]; then
    echo "Usage: $0 <NUMBER-DEPLOY> <PRIVATE-KEY> <RPC-URL> <BLOCK_TIME>"
    exit 1
fi
code_size=49152

# Function to generate the biggest contract possible on ethereum
big_contract() {
    result="616000600c6000396160006000f3"
    length=$(( ${#result} / 2 ))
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

cast_is_not_installed="This script needs cast to work (foundry tool, see here: https://book.getfoundry.sh/getting-started/installation)"

# Use cast tool to deploy asynchronously the biggest contract possible
deploy_contract() {
    # echo Estimate $(cast estimate --rpc-url $network --create $code)
    cast_command_output=$(cast send --async --legacy --gas-price 1000000000 --rpc-url $network --private-key $pk --gas-limit 207033300 --create $code)
    if [ $? -ne 0 ]; then
	echo $cast_is_not_installed
	exit 1
    fi
    echo "$cast_command_output"
}

# Retrieve the receipt of the transaction
receipt_tx() {
    cast_command_output=$(cast receipt -j $1 --rpc-url $network)
    if [ $? -ne 0 ]; then
	echo $cast_is_not_installed
	exit 1
    fi
    echo "$cast_command_output"
}

nb_success=0
nb_fail=0
deployments=()
failed_deployments=()

# Start by deploying n times all the contract
for ((i=0; i<$n; i++))
do
    tx_hash=$(deploy_contract)
    deployments+=("$tx_hash")
done

# Wait for inclusion in next blocks
sleep $block_time

# Try to get the transaction receipt of all transaction
# Note that if cast doesn't find the tx, it will retry a certain amount of times before returning an error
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

# Little summary of the failed deployment (because those are the case that are intersting when stress-testing)
if [ "$nb_fail" -gt 0 ]; then
    echo "List of failed deployments:"
    printf '%s\n' "${failed_deployments[@]}"
fi
