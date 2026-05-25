#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────
# run_monolith_native_extension.sh — bakeoff matrix EXTENSION run.
#
# Adds a single tool — "monolith-native" — at the four matrix
# durations (300 / 900 / 1800 / 3600 s) so the 2026-Q2 matrix has a
# fair Monolith-generator row alongside the existing
# "monolith-tag" (stdlib Random) and "monolith-afl-*" rows.  Uses
# Monolith's typed-primitive `declare` API + `Monolith.main`, the
# same generator framework bam / qcheck / crowbar use through their
# respective libraries.
#
# Output: appends to coverage/bakeoff_2026Q2/ledger_extension.jsonl
# (sibling to the main ledger.jsonl) so the original matrix run
# stays untouched.  Per-row artifacts under
# coverage/bakeoff_2026Q2/row_monolith-native_${d}s/.
#
# Time budget: 300+900+1800+3600 = 6600 s ≈ 1h50m sequential.
#
# Invocation:
#   nohup bash run_monolith_native_extension.sh > extension.log 2>&1 &
# ─────────────────────────────────────────────────────────────────────

set -u -o pipefail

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
  echo "[extension] FAIL: binary not found at $BIN" >&2
  exit 1
fi

DURATIONS=(300 900 1800 3600)

ledger_append () { echo "$1" >> "$LEDGER"; }

run_row () {
  local duration_s="$1"
  local label="monolith-native"
  local row_dir="$OUT_DIR/row_${label}_${duration_s}s"
  mkdir -p "$row_dir"

  echo "[extension] $(date -Iseconds) START label=$label duration_s=$duration_s"

  local binary_md5
  binary_md5=$(md5sum "$BIN" | cut -d' ' -f1)
  local source_md5
  source_md5=$(md5sum "$REPO/src/proto_alpha/lib_protocol/test/formal/staking/test/bakeoff/stateful_monolith_native.ml" 2>/dev/null | cut -d' ' -f1 || echo unknown)

  local start_time end_time measured
  start_time=$(date +%s)

  # Per-driver budget via env var.  We give Monolith.main an
  # explicit fuel via --fuel; its --timeout is bypassed in favour of
  # the env-var budget the driver checks in [prologue] (Monolith's
  # own timeout granularity = 1000 fires too late on our slow
  # scenarios).  Allow OS-level safety timeout at budget + 60s in
  # case the driver overshoots its own budget check.
  MONOLITH_BUDGET_S="$duration_s" \
  timeout $((duration_s + 60)) \
    "$BIN" --fuel "$STEP_BUDGET" \
    > "$row_dir/runner_stats.json" 2> "$row_dir/stderr.txt" || true

  end_time=$(date +%s)
  measured=$((end_time - start_time))

  local iter execs_per_sec eq_classes divergences
  iter=null; execs_per_sec=null; eq_classes=null; divergences=null
  if [ -s "$row_dir/runner_stats.json" ]; then
    iter=$(grep -oE '"iter":[0-9]+' "$row_dir/runner_stats.json" | head -1 | cut -d: -f2)
    eq_classes=$(grep -oE '"eq_classes":[0-9]+' "$row_dir/runner_stats.json" | head -1 | cut -d: -f2)
    divergences=$(grep -oE '"divergences":[0-9]+' "$row_dir/runner_stats.json" | head -1 | cut -d: -f2)
    execs_per_sec=$(grep -oE '"scen_per_s":[0-9.]+' "$row_dir/runner_stats.json" | head -1 | cut -d: -f2)
  fi

  local status="completed" reason=""
  if [ "$measured" -lt $((duration_s * 95 / 100)) ]; then
    status="postflight_failed"
    reason="duration_low (${measured}s < 0.95*${duration_s}s)"
  fi

  ledger_append "{\
\"label\":\"monolith-native\",\
\"duration_s\":$duration_s,\
\"mode\":\"budget\",\
\"model_revision\":\"$HEAD_SHA\",\
\"switch\":\"$SWITCH\",\
\"binary_md5\":\"$binary_md5\",\
\"source_md5\":\"$source_md5\",\
\"start_time\":$start_time,\
\"end_time\":$end_time,\
\"measured_duration_s\":$measured,\
\"iter\":${iter:-null},\
\"execs_per_sec\":${execs_per_sec:-null},\
\"stability_pct\":null,\
\"eq_classes\":${eq_classes:-null},\
\"divergences\":${divergences:-null},\
\"afl_crashes\":null,\
\"artifact_dir\":\"$row_dir\",\
\"status\":\"$status\",\
\"reason\":\"$reason\"\
}"

  echo "[extension] $(date -Iseconds) DONE  label=$label duration_s=$duration_s measured=${measured}s iter=${iter:-?} eq_classes=${eq_classes:-?} divergences=${divergences:-?}"
}

ledger_append "{\"event\":\"extension_start\",\"timestamp\":$(date +%s),\"head\":\"$HEAD_SHA\",\"switch\":\"$SWITCH\",\"durations\":[300,900,1800,3600],\"tool\":\"monolith-native\"}"

for d in "${DURATIONS[@]}"; do
  run_row "$d"
done

ledger_append "{\"event\":\"extension_end\",\"timestamp\":$(date +%s)}"
echo "[extension] $(date -Iseconds) ALL ROWS DONE — ledger at $LEDGER"
