#!/usr/bin/env bash

set -euo pipefail

LOG1="$1"
LOG2="$2"
OUTFILE="$3"

declare -A LOG2_TIMES

while read -r line; do
  if [[ "$line" =~ blueprint[[:space:]]([0-9]+).*replayed[[:space:]]in[[:space:]]([0-9]+(\.[0-9]+)?)ms ]]; then
    BLOCK="${BASH_REMATCH[1]}"
    TIME="${BASH_REMATCH[2]}"
    LOG2_TIMES["$BLOCK"]="$TIME"
  fi
done < <(grep "blueprint" "$LOG2")

while read -r line; do
  if [[ "$line" =~ blueprint[[:space:]]([0-9]+).*replayed[[:space:]]in[[:space:]]([0-9]+(\.[0-9]+)?)ms ]]; then
    BLOCK="${BASH_REMATCH[1]}"
    TIME1="${BASH_REMATCH[2]}"
    TIME2="${LOG2_TIMES[$BLOCK]:-N/A}"
    echo "Processing $BLOCK"
    echo "$BLOCK,$TIME1,$TIME2" >> "$OUTFILE"
  fi
done < <(grep "blueprint" "$LOG1")

echo "Done"
