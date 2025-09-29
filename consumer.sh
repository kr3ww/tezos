#!/usr/bin/env bash
set -euo pipefail

DATA_DIR=~/.tezos-dal-node-consumer
NET_ADDR="0.0.0.0:21733"   # P2P listen address for the consumer
RPC_ADDR="127.0.0.1:20733"   # RPC address for the consumer
TEMP_DIR="temp"

mkdir -p "$DATA_DIR"

rm -rf "$DATA_DIR"/config.json \
       "$DATA_DIR"/daily_logs \
       "$DATA_DIR"/store

mkdir -p "$DATA_DIR/store"

export TEZOS_DISABLE_SHARD_VALIDATION_I_KNOW_WHAT_I_AM_DOING=yes

# Start the DAL node (consumer) in background, log to consumer.log
./octez-dal-node run \
  --data-dir "$DATA_DIR" \
  --net-addr "$NET_ADDR" \
  --rpc-addr "$RPC_ADDR" \
  --producer-profile 1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31 \
  --peers 127.0.0.1:11732,127.0.0.1:11742,127.0.0.1:11752,127.0.0.1:11762 \
  --disable-amplification \
  --disable-shard-validation \
  > consumer.log 2>&1 &

DAL_PID=$!
echo "[consumer] octez-dal-node PID=$DAL_PID (logs: consumer.log, data-dir: $DATA_DIR)"
echo "[consumer] net-addr=$NET_ADDR  rpc-addr=$RPC_ADDR"

psrecord "$DAL_PID" \
  --log "${TEMP_DIR}/consumer_dal_${DAL_PID}.log" \
  --plot "consumer_dal_psrecord.png" \
  --interval 2 \
  >/dev/null 2>&1 &

echo "[consumer] psrecord started for PID=$DAL_PID (consumer_dal_${DAL_PID}.log, consumer_dal_mem_${DAL_PID}.png)"

echo
echo "[consumer] To stop:"
echo "  kill -TERM $DAL_PID                          # stop the DAL node"
echo "  pkill -f \"psrecord $DAL_PID\"         # stop psrecord (optional)"
echo "  tail -f consumer.log                   # watch logs"
echo "  htop -p $DAL_PID"
echo

exec htop -p "$DAL_PID"
