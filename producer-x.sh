#!/usr/bin/env bash
set -euo pipefail

# Usage check
if (( $# < 2 )); then
  echo "Usage: $0 <PRODUCER_ID:int> <PRODUCER_SLOTS:csv>"
  echo "Ex:    $0 3 1,2,3,4,5,6,7,8,9,10,11,12"
  exit 64
fi

PRODUCER_ID="$1"
PRODUCER_SLOTS="$2"

# Compute port (base 11732, step 10)
PRODUCER_P2P_PORT=$((11732 + 10 * PRODUCER_ID))
PRODUCER_RPC_PORT=$((10732 + 10 * PRODUCER_ID))

# Paths & files
DATA_DIR="$HOME/.tezos-dal-node-producer-$PRODUCER_ID"
PRODUCER_LOG="producer-${PRODUCER_ID}.log"
TEMP_DIR="temp"
mkdir -p "$DATA_DIR" "$DATA_DIR/store" "$TEMP_DIR"

# Clean specific items (without cd)
rm -rf "$DATA_DIR/config.json" \
       "$DATA_DIR/daily_logs" \
       "$DATA_DIR/store"

mkdir -p "$DATA_DIR/store"

# Test-only: disable shard validation
export TEZOS_DISABLE_SHARD_VALIDATION_I_KNOW_WHAT_I_AM_DOING=yes

# Resolve node binary (PATH first, fallback to local)
OCTEZ_DAL_NODE_BIN="$(command -v octez-dal-node 2>/dev/null || echo ./octez-dal-node)"

# Start the DAL node in background
"$OCTEZ_DAL_NODE_BIN" run \
  --data-dir "$DATA_DIR" \
  --producer-profile "$PRODUCER_SLOTS" \
  --disable-amplification \
  --disable-shard-validation \
  --net-addr 0.0.0.0:$PRODUCER_P2P_PORT \
  --rpc-addr 127.0.0.1:$PRODUCER_RPC_PORT \
  --peers 127.0.0.1:21733 \
  >"$PRODUCER_LOG" 2>&1 &

DAL_PID=$!
echo "[producer:$PRODUCER_ID] octez-dal-node PID=$DAL_PID (log: $PRODUCER_LOG, data-dir: $DATA_DIR, P2P port: $PRODUCER_P2P_PORT), RPC port: $PRODUCER_RPC_PORT)"

psrecord "$DAL_PID" \
         --log "${TEMP_DIR}/producer_dal_${DAL_PID}.log" \
         --plot "producer_${PRODUCER_ID}_dal_psrecord.png" \
         --interval 2 \
         >/dev/null 2>&1 &

echo "[producer:$PRODUCER_ID] psrecord started for PID=$DAL_PID (${TEMP_DIR}/dal_${DAL_PID}.log, producer_${PRODUCER_ID}_psrecord.png)"

echo
echo "[producer:$PRODUCER_ID] To stop:"
echo "  kill -TERM $DAL_PID                 # stop DAL node"
echo "  pkill -f \"psrecord $DAL_PID\"  # stop psrecord (if running)"
echo "  tail -f $PRODUCER_LOG"
echo

htop -p "$DAL_PID"
