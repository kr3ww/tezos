#!/bin/bash

cd .. && cd ..

TEZOS_DIR=$(pwd)

DATA_DIR="$TEZOS_DIR/local_test"
NETWORK="mainnet"
RPC_PORT=8545
RPC_URL="http://localhost:$RPC_PORT"

LOGFILE="$DATA_DIR/node_logs.txt"

./octez-evm-node run observer --network $NETWORK --data-dir $DATA_DIR --init-from-snapshot --dont-track-rollup-node --history rolling:1  > $LOGFILE 2>&1 & 

PID=$!

duration=60*10  
end=$((SECONDS + duration)) 

SEARCH="the EVM node RPC server (resto) is listening to 127.0.0.1:$RPC_PORT"

echo "Waiting for '$SEARCH' in $LOGFILE..."

until grep -q "$SEARCH" "$LOGFILE"; do
  sleep 2
done

echo "Server initiated..."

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

kill $PID