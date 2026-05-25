#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────
# run_monolith_native_single_row.sh — invoke ONE monolith-native row.
#
# Counterpart to run_monolith_native_extension.sh.  Designed to be
# called manually (or via a wrapper with gaps between calls) for a
# single duration, so each row gets a fresh OS-level process context
# (no shell-state carryover from prior rows in the same script).
#
# The matrix-extension run via the sequential script
# (run_monolith_native_extension.sh) showed progressive per-process
# slowdown — first row clean at 1.44 scen/s, subsequent rows
# degrading to 0.01 scen/s — that the per-row isolated tests do not
# exhibit.  Splitting the rows into separate script invocations is
# the workaround.
#
# Usage:
#   bash run_monolith_native_single_row.sh <duration_s>
# ─────────────────────────────────────────────────────────────────────

set -u -o pipefail

DURATION_S="${1:?usage: run_monolith_native_single_row.sh <duration_s>}"

REPO="${REPO:-$HOME/tezos}"
OUT_DIR="${OUT_DIR:-$REPO/src/proto_alpha/lib_protocol/test/formal/staking/coverage/bakeoff_2026Q2}"
STEP_BUDGET=50

HEAD_SHA=$(cd "$REPO" && git rev-parse HEAD)
SWITCH=$(cd "$REPO" && opam switch show 2>/dev/null || echo unknown)

BAKEOFF_DIR="$REPO/_build/default/src/proto_alpha/lib_protocol/test/formal/staking/test/bakeoff"
BIN="$BAKEOFF_DIR/stateful_monolith_native.exe"

mkdir -p "$OUT_DIR"
LEDGER="$OUT_DIR/ledger_extension.jsonl"

if [ ! -x "$BIN" ]; then
  echo "[single-row] FAIL: binary not found at $BIN" >&2
  exit 1
fi

LABEL="monolith-native"
ROW_DIR="$OUT_DIR/row_${LABEL}_${DURATION_S}s"
mkdir -p "$ROW_DIR"

echo "[single-row] $(date -Iseconds) START label=$LABEL duration_s=$DURATION_S"

BINARY_MD5=$(md5sum "$BIN" | cut -d' ' -f1)
SOURCE_MD5=$(md5sum "$REPO/src/proto_alpha/lib_protocol/test/formal/staking/test/bakeoff/stateful_monolith_native.ml" 2>/dev/null | cut -d' ' -f1 || echo unknown)

START_TIME=$(date +%s)

MONOLITH_BUDGET_S="$DURATION_S" \
  timeout $((DURATION_S + 60)) \
  "$BIN" --fuel "$STEP_BUDGET" \
  > "$ROW_DIR/runner_stats.json" 2> "$ROW_DIR/stderr.txt" || true

END_TIME=$(date +%s)
MEASURED=$((END_TIME - START_TIME))

ITER=null; EXECS_PER_SEC=null; EQ_CLASSES=null; DIVERGENCES=null
if [ -s "$ROW_DIR/runner_stats.json" ]; then
  ITER=$(grep -oE '"iter":[0-9]+' "$ROW_DIR/runner_stats.json" | head -1 | cut -d: -f2)
  EQ_CLASSES=$(grep -oE '"eq_classes":[0-9]+' "$ROW_DIR/runner_stats.json" | head -1 | cut -d: -f2)
  DIVERGENCES=$(grep -oE '"divergences":[0-9]+' "$ROW_DIR/runner_stats.json" | head -1 | cut -d: -f2)
  EXECS_PER_SEC=$(grep -oE '"scen_per_s":[0-9.]+' "$ROW_DIR/runner_stats.json" | head -1 | cut -d: -f2)
fi

STATUS="completed"
REASON=""
if [ "$MEASURED" -lt $((DURATION_S * 95 / 100)) ]; then
  STATUS="postflight_failed"
  REASON="duration_low (${MEASURED}s < 0.95*${DURATION_S}s)"
fi

cat >> "$LEDGER" <<EOF
{"label":"monolith-native","duration_s":$DURATION_S,"mode":"budget","model_revision":"$HEAD_SHA","switch":"$SWITCH","binary_md5":"$BINARY_MD5","source_md5":"$SOURCE_MD5","start_time":$START_TIME,"end_time":$END_TIME,"measured_duration_s":$MEASURED,"iter":${ITER:-null},"execs_per_sec":${EXECS_PER_SEC:-null},"stability_pct":null,"eq_classes":${EQ_CLASSES:-null},"divergences":${DIVERGENCES:-null},"afl_crashes":null,"artifact_dir":"$ROW_DIR","status":"$STATUS","reason":"$REASON"}
EOF

echo "[single-row] $(date -Iseconds) DONE  label=$LABEL duration_s=$DURATION_S measured=${MEASURED}s iter=${ITER:-?} eq_classes=${EQ_CLASSES:-?} divergences=${DIVERGENCES:-?}"
