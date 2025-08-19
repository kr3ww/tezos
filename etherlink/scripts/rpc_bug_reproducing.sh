#!/bin/bash

wait_until_server_ready(){
    SEARCH="the EVM node RPC server (resto) is listening to 127.0.0.1:$1"

    echo "Waiting for '$SEARCH' in $2..."

    until grep -q "$SEARCH" "$2"; do
        sleep 2
    done
}    
    
cd .. && cd ..

TEZOS_DIR=$(pwd)

DATA_DIR="$TEZOS_DIR/local_test"
NETWORK="mainnet"

OBSERVER_RPC_PORT=8545
OBSERVER_RPC_URL="http://localhost:$OBSERVER_RPC_PORT"

RPC_PORT=8546
RPC_URL="http://localhost:$RPC_PORT"

OBSERVER_LOGFILE="$DATA_DIR/observer_logs.txt"
RPC_LOGFILE="$DATA_DIR/rpc_logs.txt"

./octez-evm-node run observer --network $NETWORK --data-dir $DATA_DIR --init-from-snapshot --dont-track-rollup-node --history rolling:1  > $OBSERVER_LOGFILE 2>&1 &

OBSERVER_PID=$!

wait_until_server_ready $OBSERVER_RPC_PORT $OBSERVER_LOGFILE

./octez-evm-node experimental run rpc --data-dir $DATA_DIR --rpc-port $RPC_PORT --evm-node-endpoint $OBSERVER_RPC_URL  > $RPC_LOGFILE 2>&1 &

RPC_PID=$!

wait_until_server_ready $RPC_PORT $RPC_LOGFILE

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

kill $OBSERVER_PID
kill $RPC_PID