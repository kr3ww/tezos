# SPDX-FileCopyrightText: 2024 Functori <contact@functori.com>
#
# SPDX-License-Identifier: MIT

#!/bin/bash

if [ "$#" -ne 3 ]; then
    echo "Usage: $0 <NUMBER-DEPLOY> <PRIVATE-KEY> <RPC-URL>"
    exit 1
fi

n=$1
pk=$2
network=$3
code=$(<code.eth)

deploy_contract() {
    cast send -j --legacy --gas-price 1000000000000 --rpc-url $network --private-key $pk --gas-limit 6000000 --create $code
}

nb_success=0
nb_fail=0
failed_deployments=()
for ((i=1; i<=$n; i++))
do
    result=$(deploy_contract)
    status=$(echo "$result" | jq -r '.status')
    tx_hash=$(echo "$result" | jq -r '.transactionHash')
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
