#!/bin/bash

RPC_URL="https://optimistic-mainnet-etherlink-rpc-66dft.zeeve.net/x711L2bAq0mZ8wT3rV1k/rpc"

duration=60*10
end=$((SECONDS + duration)) 

while [ $SECONDS -lt $end ];
do
  BLOCK_HEX=$(curl -s \
  -X POST \
  -H "Content-Type: application/json" \
  --data '{"jsonrpc":"2.0","method":"eth_blockNumber","params":[],"id":1}' \
  $RPC_URL | jq -r '.result')

  echo "Latest block number (hex): $BLOCK_HEX"

  BLOCK_INFO=$(curl -s \
  -X POST \
  -H "Content-Type: application/json" \
  --data '{"jsonrpc":"2.0","method":"eth_getBlockByNumber","params":["'"$BLOCK_HEX"'", false],"id":1}' \
  $RPC_URL)

  
  if echo "$BLOCK_INFO" | grep -q "result"; then
    echo "eth_getBlockByNumber works as expected for this block"
  elif echo "$BLOCK_INFO" | grep -q "error"; then
    echo "Error detected: $BLOCK_INFO"
    break
  fi

done

echo "Done!"

