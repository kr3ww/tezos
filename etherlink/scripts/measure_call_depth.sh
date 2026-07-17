#!/bin/bash

# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>
#
# SPDX-License-Identifier: MIT

# Replay a range of blocks against a watermark kernel and record the highest
# WASM call depth each one reaches.
#
# The result is the empirical floor the instrumenter's depth ceiling has to
# clear: if real traffic tops out far below it, the ceiling cannot be trapping
# legal transactions. See etherlink/docs/src/call_depth_watermark.md.
#
# Every way this measurement goes wrong is silent -- a missing RUST_LOG, a
# kernel built without --watermark, or native execution bypassing the WASM all
# produce a clean-looking run and an empty result. So the preflight checks below
# are the point of the script, not ceremony.

set -euo pipefail

NODE=${NODE:-./octez-evm-node}
KERNEL=${KERNEL:-evm_kernel_watermark.wasm}
DATA_DIR=${DATA_DIR:-}
OUT=${OUT:-call_depth.csv}
FROM=""
TO=""
RESUME=0

# The global a --watermark kernel exports. Kept in sync with
# src/kernel_sdk/instrument (WATERMARK_EXPORT) and lib_wasm_runtime.
readonly WATERMARK_EXPORT="__max_call_depth_reached"
readonly LOG_TARGET="octez_evm_node_wasm_runtime=info"

usage() {
  cat << EOF
usage: $(basename "$0") --from <level> --to <level> --data-dir <dir> [options]

Replays each block in [from, to] against a watermark kernel and writes
"level,max_call_depth" rows to a CSV.

Required:
  --from <level>      first block level to replay
  --to <level>        last block level to replay (inclusive)
  --data-dir <dir>    EVM node data directory holding the blocks

Options:
  --kernel <path>     watermark kernel        (default: $KERNEL)
  --node <path>       octez-evm-node binary   (default: $NODE)
  --out <path>        output CSV              (default: $OUT)
  --resume            skip levels already present in the CSV
  -h, --help          this message

Build the kernel first:
  make -f etherlink.mk evm_kernel_watermark.wasm

Each block is replayed in its own process, on top of its own recorded
pre-state. The ranged "replay blueprints from .. to .." form cannot be used: it
chains state, and a patched kernel makes the state root diverge, so the block
after the first fails to apply.
EOF
}

die() {
  echo "error: $*" >&2
  exit 1
}

while [ $# -gt 0 ]; do
  case "$1" in
  --from)
    FROM=${2:-}
    shift 2
    ;;
  --to)
    TO=${2:-}
    shift 2
    ;;
  --data-dir)
    DATA_DIR=${2:-}
    shift 2
    ;;
  --kernel)
    KERNEL=${2:-}
    shift 2
    ;;
  --node)
    NODE=${2:-}
    shift 2
    ;;
  --out)
    OUT=${2:-}
    shift 2
    ;;
  --resume)
    RESUME=1
    shift
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  *) die "unknown argument: $1" ;;
  esac
done

# -- preflight ---------------------------------------------------------------

[ -n "$FROM" ] && [ -n "$TO" ] || {
  usage >&2
  exit 2
}
[ -n "$DATA_DIR" ] || die "--data-dir is required"

case "$FROM$TO" in
*[!0-9]*) die "--from and --to must be block levels" ;;
esac
[ "$FROM" -le "$TO" ] || die "--from ($FROM) is above --to ($TO)"

[ -x "$NODE" ] || die "no octez-evm-node at '$NODE' (--node)"
[ -d "$DATA_DIR" ] || die "no data directory at '$DATA_DIR' (--data-dir)"
[ -f "$KERNEL" ] || die "no kernel at '$KERNEL' (--kernel)
       build one with: make -f etherlink.mk evm_kernel_watermark.wasm"

# A kernel built without --watermark carries no counter, so the run would
# produce an empty CSV and look fine. The export name appears verbatim in the
# binary, so grep suffices and wabt is not required.
grep -qa "$WATERMARK_EXPORT" "$KERNEL" || die "'$KERNEL' does not export $WATERMARK_EXPORT
       It was built without --watermark, so it records no depth.
       Rebuild: make -f etherlink.mk evm_kernel_watermark.wasm"

# -- replay ------------------------------------------------------------------

replay_one() {
  # Prints the depth on stdout, or nothing if the block yielded none.
  # Never fails the script: a block that cannot be replayed is data, not a bug.
  local level=$1 output
  output=$(
    RUST_LOG="$LOG_TARGET" "$NODE" replay blueprint "$level" \
      --kernel "$KERNEL" \
      --native-execution-policy never \
      --data-dir "$DATA_DIR" 2>&1
  ) || true
  # The node emits one line per kernel_run; the last is the block's total.
  # "with divergence" is expected: the patched kernel's bytes are in durable
  # storage, so the state root cannot match. Execution is unchanged.
  #
  # No match is the normal "this block reported nothing" answer, so swallow
  # grep's exit status: under `set -o pipefail` it would otherwise fail this
  # function, and `set -e` would kill the script before the caller could say
  # why -- leaving exactly the silent empty CSV this script exists to prevent.
  local depth
  depth=$(grep -o "max_call_depth_reached [0-9]*" <<< "$output" | tail -1) || true
  printf '%s' "${depth##* }"
}

declare -A seen=()
if [ "$RESUME" -eq 1 ] && [ -f "$OUT" ]; then
  while IFS=, read -r level _; do
    [ "$level" = "level" ] && continue
    seen[$level]=1
  done < "$OUT"
  echo "resuming: ${#seen[@]} level(s) already in $OUT"
else
  echo "level,max_call_depth" > "$OUT"
fi

total=$((TO - FROM + 1))
done_n=0
failed=0
echo "replaying $total block(s) [$FROM, $TO] against $KERNEL"

for ((level = FROM; level <= TO; level++)); do
  if [ -n "${seen[$level]:-}" ]; then continue; fi

  depth=$(replay_one "$level")
  done_n=$((done_n + 1))

  if [ -z "$depth" ]; then
    # The first block yielding nothing means the setup is wrong, not that the
    # block is odd. Stop rather than write a CSV of blanks.
    if [ "$done_n" -eq 1 ]; then
      die "block $FROM reported no depth.

       The replay ran but emitted no '$WATERMARK_EXPORT' line. Likely one of:
         * '$NODE' predates the lib_wasm_runtime change that reads the global
           -- rebuild it (the Rust runtime is linked into the OCaml binary);
         * the block is not in '$DATA_DIR' (a rolling history may have pruned
           it) -- try a level nearer the head.

       Re-run this one by hand to see the node's own output:
         RUST_LOG=$LOG_TARGET $NODE replay blueprint $FROM \\
             --kernel $KERNEL --native-execution-policy never \\
             --data-dir $DATA_DIR"
    fi
    failed=$((failed + 1))
    echo "$level," >> "$OUT"
    printf '\r  %d/%d  level %d: no depth (%d failed)' \
      "$done_n" "$total" "$level" "$failed"
    continue
  fi

  echo "$level,$depth" >> "$OUT"
  printf '\r  %d/%d  level %d: depth %s' "$done_n" "$total" "$level" "$depth"
done
printf '\n'

# -- summary -----------------------------------------------------------------

echo
echo "wrote $OUT"
awk -F, 'NR>1 && $2 != "" {
    n++; d[n] = $2; sum += $2
    if ($2 > max) { max = $2; at = $1 }
  }
  END {
    if (n == 0) { print "  no depths recorded"; exit }
    asort(d)
    printf "  blocks measured : %d\n", n
    printf "  max depth       : %d  (level %d)\n", max, at
    printf "  mean            : %.1f\n", sum / n
    printf "  median          : %d\n", d[int(n * 0.5) + (n % 2)]
    printf "  p90 / p99       : %d / %d\n", d[int(n * 0.9)], d[int(n * 0.99)]
    printf "\n  ceiling is 2000; observed max leaves %.1fx headroom\n", 2000 / max
  }' "$OUT" 2> /dev/null ||
  echo "  (install gawk for the summary; the CSV is complete regardless)"

[ "$failed" -gt 0 ] && echo "  $failed block(s) reported no depth; rows left blank"
exit 0
