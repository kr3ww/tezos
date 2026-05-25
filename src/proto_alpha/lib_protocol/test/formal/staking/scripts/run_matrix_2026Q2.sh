#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────
# run_matrix_2026Q2.sh — drive the 6 tools × 4 durations bakeoff
# matrix per BENCHMARK_POLICY.md (2026-05-11 revision).
#
# Per-duration batching:
#   all 6 rows at 300 s → all 6 at 900 s → all 6 at 1800 s → all 6 at 3600 s
#
# Coverage capture is via post-run AFL-corpus replay (bisect-
# instrumented build is a separate concern handled after this matrix
# completes).  This script captures: runner_stats / fuzzer_stats /
# eq_classes / scenarios_sample / scenarios_extremes / afl_stability /
# divergences / corpus.
#
# Invocation:
#   nohup bash run_matrix_2026Q2.sh > matrix.log 2>&1 &
#
# Monitoring:
#   tail -f matrix.log
#   tail -f $OUT_DIR/ledger.jsonl
# ─────────────────────────────────────────────────────────────────────

set -u -o pipefail

REPO="${REPO:-$HOME/tezos}"
OUT_DIR="${OUT_DIR:-$REPO/src/proto_alpha/lib_protocol/test/formal/staking/coverage/bakeoff_2026Q2}"
SEEDS_DIR="${SEEDS_DIR:-/tmp/bakeoff_2026Q2_seeds}"
STEP_BUDGET=50

HEAD_SHA=$(cd "$REPO" && git rev-parse HEAD)
SWITCH=$(cd "$REPO" && opam switch show 2>/dev/null || echo unknown)

BAKEOFF_DIR="$REPO/_build/default/src/proto_alpha/lib_protocol/test/formal/staking/test/bakeoff"

mkdir -p "$OUT_DIR" "$SEEDS_DIR"
[ -f "$SEEDS_DIR/seed" ] || dd if=/dev/urandom of="$SEEDS_DIR/seed" bs=250 count=1 2>/dev/null
SEED_MD5=$(md5sum "$SEEDS_DIR/seed" | cut -d' ' -f1)

LEDGER="$OUT_DIR/ledger.jsonl"

# Tool rows: label | binary | mode | extra_env
# mode is "budget" (random drivers; binary takes budget_s + step_budget args)
# or       "afl"    (afl-fuzz wrapped)
TOOLS=(
  "bam|$BAKEOFF_DIR/stateful_bam.exe|budget|"
  "qcheck|$BAKEOFF_DIR/stateful_qcheck.exe|budget|"
  "monolith|$BAKEOFF_DIR/stateful_monolith.exe|budget|"
  "monolith-afl-seeded|$BAKEOFF_DIR/stateful_monolith_afl_forkexec.exe|afl|"
  "monolith-afl-unseeded|$BAKEOFF_DIR/stateful_monolith_afl_forkexec.exe|afl|STAKING_UNSEEDED=1"
  "crowbar|$BAKEOFF_DIR/stateful_crowbar.exe|afl|"
)

DURATIONS=(300 900 1800 3600)

# JSON-escape a string for ledger output
json_escape () { printf '%s' "$1" | python3 -c 'import sys, json; print(json.dumps(sys.stdin.read()), end="")'; }

ledger_append () {
  echo "$1" >> "$LEDGER"
}

run_row () {
  local label="$1" bin="$2" mode="$3" extra_env="$4" duration_s="$5"
  local row_dir="$OUT_DIR/row_${label}_${duration_s}s"
  mkdir -p "$row_dir"

  echo "[matrix] $(date -Iseconds) START label=$label duration_s=$duration_s mode=$mode"

  if [ ! -x "$bin" ]; then
    echo "[matrix]   PREFLIGHT FAIL: binary not found at $bin"
    ledger_append "{\"label\":\"$label\",\"duration_s\":$duration_s,\"status\":\"preflight_failed\",\"reason\":\"binary_missing\"}"
    return
  fi

  local binary_md5
  binary_md5=$(md5sum "$bin" | cut -d' ' -f1)
  local source_md5
  source_md5=$(md5sum "$BAKEOFF_DIR/../bakeoff/bakeoff_stateful.ml" 2>/dev/null | cut -d' ' -f1 || echo unknown)

  local start_time
  start_time=$(date +%s)

  if [ "$mode" = "budget" ]; then
    # Random driver: budget_s + step_budget args
    SCENARIO_EXTREMES_FILE="$row_dir/scenarios_extremes.json" \
    SCENARIOS_SAMPLE_FILE="$row_dir/scenarios_sample.json" \
    env $extra_env "$bin" "$duration_s" "$STEP_BUDGET" \
      > "$row_dir/runner_stats.json" 2> "$row_dir/stderr.txt" || true
  else
    # AFL-fuzz wrapped
    local afl_out="$row_dir/afl_out"
    rm -rf "$afl_out"
    mkdir -p "$afl_out"
    # Use a row-local seeds dir so AFL doesn't mutate the shared one
    local row_seeds="$row_dir/in"
    mkdir -p "$row_seeds"
    cp "$SEEDS_DIR/seed" "$row_seeds/seed"
    env AFL_QUIET=1 AFL_NO_AFFINITY=1 $extra_env \
      timeout $((duration_s + 120)) \
      afl-fuzz -V "$duration_s" -i "$row_seeds" -o "$afl_out" -t 30000 \
        -- "$bin" \
      > "$row_dir/afl_log.txt" 2>&1 || true
    # Copy fuzzer_stats out as canonical row stats
    if [ -f "$afl_out/default/fuzzer_stats" ]; then
      cp "$afl_out/default/fuzzer_stats" "$row_dir/fuzzer_stats.txt"
    fi
    # Capture corpus copy
    if [ -d "$afl_out/default/queue" ]; then
      cp -r "$afl_out/default/queue" "$row_dir/corpus"
    fi
  fi

  local end_time
  end_time=$(date +%s)
  local measured=$((end_time - start_time))

  # Extract a few headline metrics for the ledger line.
  local iter=null
  local execs_per_sec=null
  local stability=null
  local eq_classes=null
  local divergences=null
  local crashes=null
  if [ "$mode" = "budget" ]; then
    # Random rows print a one-line JSON to stdout (= runner_stats.json)
    if [ -s "$row_dir/runner_stats.json" ]; then
      iter=$(grep -oE '"iter":[0-9]+' "$row_dir/runner_stats.json" | head -1 | cut -d: -f2)
      eq_classes=$(grep -oE '"eq_classes":[0-9]+' "$row_dir/runner_stats.json" | head -1 | cut -d: -f2)
      divergences=$(grep -oE '"divergences":[0-9]+' "$row_dir/runner_stats.json" | head -1 | cut -d: -f2)
      execs_per_sec=$(grep -oE '"scen_per_s":[0-9.]+' "$row_dir/runner_stats.json" | head -1 | cut -d: -f2)
    fi
  else
    if [ -s "$row_dir/fuzzer_stats.txt" ]; then
      iter=$(grep -oE '^execs_done\s*:\s*[0-9]+' "$row_dir/fuzzer_stats.txt" | head -1 | grep -oE '[0-9]+$')
      execs_per_sec=$(grep -oE '^execs_per_sec\s*:\s*[0-9.]+' "$row_dir/fuzzer_stats.txt" | head -1 | grep -oE '[0-9.]+$')
      stability=$(grep -oE '^stability\s*:\s*[0-9.]+' "$row_dir/fuzzer_stats.txt" | head -1 | grep -oE '[0-9.]+$')
      crashes=$(grep -oE '^saved_crashes\s*:\s*[0-9]+' "$row_dir/fuzzer_stats.txt" | head -1 | grep -oE '[0-9]+$')
    fi
  fi

  local status="completed"
  local reason=""
  if [ "$measured" -lt $((duration_s * 95 / 100)) ]; then
    status="postflight_failed"
    reason="duration_low (${measured}s < 0.95*${duration_s}s)"
  fi

  ledger_append "{\
\"label\":\"$label\",\
\"duration_s\":$duration_s,\
\"mode\":\"$mode\",\
\"model_revision\":\"$HEAD_SHA\",\
\"switch\":\"$SWITCH\",\
\"binary_md5\":\"$binary_md5\",\
\"source_md5\":\"$source_md5\",\
\"seed_md5\":\"$SEED_MD5\",\
\"start_time\":$start_time,\
\"end_time\":$end_time,\
\"measured_duration_s\":$measured,\
\"iter\":${iter:-null},\
\"execs_per_sec\":${execs_per_sec:-null},\
\"stability_pct\":${stability:-null},\
\"eq_classes\":${eq_classes:-null},\
\"divergences\":${divergences:-null},\
\"afl_crashes\":${crashes:-null},\
\"artifact_dir\":\"$row_dir\",\
\"status\":\"$status\",\
\"reason\":\"$reason\"\
}"

  echo "[matrix] $(date -Iseconds) DONE  label=$label duration_s=$duration_s measured=${measured}s iter=${iter:-?} stability=${stability:-?} eq_classes=${eq_classes:-?} divergences=${divergences:-?}"
}

# Pre-flight: write a header line to the ledger.
ledger_append "{\"event\":\"matrix_start\",\"timestamp\":$(date +%s),\"head\":\"$HEAD_SHA\",\"switch\":\"$SWITCH\",\"durations\":[300,900,1800,3600],\"tools\":[\"bam\",\"qcheck\",\"monolith\",\"monolith-afl-seeded\",\"monolith-afl-unseeded\",\"crowbar\"]}"

# Sweep
for d in "${DURATIONS[@]}"; do
  echo "════════════════════════════════════════"
  echo "[matrix] $(date -Iseconds) DURATION BAND: ${d}s — 6 rows"
  echo "════════════════════════════════════════"
  for t in "${TOOLS[@]}"; do
    IFS='|' read -r label bin mode extra_env <<< "$t"
    run_row "$label" "$bin" "$mode" "$extra_env" "$d"
  done
  echo "[matrix] $(date -Iseconds) DURATION BAND ${d}s COMPLETE"
done

ledger_append "{\"event\":\"matrix_end\",\"timestamp\":$(date +%s)}"
echo "[matrix] $(date -Iseconds) ALL ROWS DONE — ledger at $LEDGER"
