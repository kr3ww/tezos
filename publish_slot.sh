#!/usr/bin/env bash

# Usage: ./publish_slot.sh <producer> <slot_index>
producer_id=${1:?Usage: $0 <producer> <slot_index>}
slot_index=${2:?Usage: $0<producer>  <slot_index>}

L1_RPC="${L1_RPC:-http://127.0.0.1:8732}"

payload="Hello DAL $producer_id from Functori!"

DAL_PORT=$((10732 + 10 * $producer_id))
DAL_RPC="http://127.0.0.1:${DAL_PORT}"

echo "injecting the slot into $DAL_RPC"

json_payload=$(printf '%s' "$payload" | jq -Rs .)

res=$(curl -sS -X POST "${DAL_RPC}/slots" \
           -H "Content-Type: application/json" \
           --data "${json_payload}")

commitment=$(echo "$res" | jq -r '.commitment // empty')
proof=$(echo "$res" | jq -r '.commitment_proof // empty')

if [[ -z "$commitment" || -z "$proof" ]]; then
  echo "DAL /slots returned no commitment/proof. Raw response:" >&2
  echo "$res" >&2
  exit 1
fi

echo "COMMITMENT IS $commitment"
echo "COMMITMENT_PROOF IS $proof"

while true; do
  ./octez-client -E "$L1_RPC" \
    publish dal commitment "$commitment" from "pub-$slot_index" \
    for slot "$slot_index" with proof "$proof"

  sleep 0.1
done
