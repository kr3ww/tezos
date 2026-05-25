#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────
# run_full_bakeoff.sh — enforce BENCHMARK_POLICY.md
#
# Runs the 5-row, 1 h Level B bakeoff with preflight / inflight /
# postflight gates, a ledger, and dual-axis (domain + source-code)
# coverage.  Every row either reaches `status: completed` or its
# ledger entry records exactly which gate failed.  Nothing is
# extrapolated, nothing is typed by hand, nothing is declared done
# silently.
#
# Invocation (inside Lima VM):
#   bash run_full_bakeoff.sh [OUT_DIR]
# Default OUT_DIR: /tmp/bakeoff_1h
#
# Pre-requisites:
#   - Lima VM with AFL-instrumented OCaml switch (afl_instrument:true)
#   - bisect_ppx installed (dune --instrument-with bisect_ppx)
#   - afl-fuzz available in PATH
#   - Source tree checked out at $REPO below and built at $REPO/_build/
# ─────────────────────────────────────────────────────────────────────

set -u -o pipefail

REPO="${REPO:-/home/zaynah.guest/tezos}"
OUT_DIR="${1:-/tmp/bakeoff_1h}"
BUDGET_S="${BUDGET_S:-3600}"
STEP_BUDGET="${STEP_BUDGET:-50}"
SEEDS_DIR="${SEEDS_DIR:-/tmp/afl_seeds}"
# Duration postflight threshold as fraction of budget.  Production
# bakeoff uses 0.95; smoke tests loosen to 0.5 so 60 s probes can
# still produce a "completed" row when AFL forkserver init steals
# ~20 s.
DURATION_THRESHOLD_PCT="${DURATION_THRESHOLD_PCT:-0.95}"

BAKEOFF_DIR="$REPO/src/proto_alpha/lib_protocol/test/formal/staking/test/bakeoff"
TESTHELPERS_DIR="$REPO/src/proto_alpha/lib_protocol/test/formal/staking/test_helpers"
BUILD_DIR="$REPO/_build/default/src/proto_alpha/lib_protocol/test/formal/staking/test/bakeoff"

BIN_BAM="$BUILD_DIR/stateful_bam.exe"
BIN_QCHECK="$BUILD_DIR/stateful_qcheck.exe"
BIN_MONOLITH="$BUILD_DIR/stateful_monolith.exe"
BIN_AFL="$BUILD_DIR/stateful_monolith_afl.exe"
BIN_REPLAY="$BUILD_DIR/replay_afl_corpus.exe"

SRC_BAKEOFF="$BAKEOFF_DIR/bakeoff_stateful.ml"
SRC_MACHINE="$TESTHELPERS_DIR/staking_machine.ml"

LEDGER="$OUT_DIR/ledger.jsonl"

mkdir -p "$OUT_DIR"

# ─── helpers ────────────────────────────────────────────────────────

md5_of() { md5sum "$1" 2>/dev/null | cut -d' ' -f1; }

json_escape() { printf '%s' "$1" | python3 -c 'import sys, json; print(json.dumps(sys.stdin.read()))'; }

jsonl_append() {
  # append a single JSON line to the ledger; prints the line number
  # where it was written so the caller can echo ledger#L<n>.
  echo "$1" >> "$LEDGER"
  wc -l < "$LEDGER" | tr -d ' '
}

jsonl_update_last_n() {
  # replace the Nth line of the ledger with $2.
  local n="$1" new="$2" tmp
  tmp=$(mktemp)
  awk -v n="$n" -v new="$new" 'NR==n{print new; next} {print}' "$LEDGER" > "$tmp"
  mv "$tmp" "$LEDGER"
}

preflight() {
  # $1=row $2=tool $3=binary $4=source_driver
  local row="$1" tool="$2" bin="$3" drv="$4"
  local artdir="$OUT_DIR/row_${row}_${tool}"
  mkdir -p "$artdir"
  [ -x "$bin" ] || { echo "PREFLIGHT FAIL: $bin missing" >&2; return 1; }
  [ -r "$SRC_BAKEOFF" ] || { echo "PREFLIGHT FAIL: $SRC_BAKEOFF missing" >&2; return 1; }
  [ -r "$SRC_MACHINE" ] || { echo "PREFLIGHT FAIL: $SRC_MACHINE missing" >&2; return 1; }
  [ -r "$drv" ] || { echo "PREFLIGHT FAIL: $drv missing" >&2; return 1; }
  md5_of "$bin" > "$artdir/binary.md5"
  {
    md5_of "$SRC_BAKEOFF"
    md5_of "$SRC_MACHINE"
    md5_of "$drv"
  } > "$artdir/source.md5"
  return 0
}

postflight_gate() {
  # $1=artdir $2=budget_s → echoes measured_duration_s, returns 0 on pass
  local artdir="$1" budget="$2"
  local dur="0"
  if [ -r "$artdir/fuzzer_stats" ]; then
    local rt
    rt=$(awk -F':' '/^run_time/{gsub(/ /,"",$2); print $2}' "$artdir/fuzzer_stats")
    dur="${rt:-0}"
  elif [ -r "$artdir/runner_stats.json" ]; then
    dur=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["time_s"])' "$artdir/runner_stats.json" 2>/dev/null || echo 0)
  fi
  local threshold
  threshold=$(python3 -c "print(int($DURATION_THRESHOLD_PCT * $budget))")
  local ok_dur=0
  if python3 -c "import sys;sys.exit(0 if float('$dur') >= $threshold else 1)"; then ok_dur=1; fi

  local ok_art=0
  if [ -s "$artdir/bisect_report.txt" ] && [ -s "$artdir/scenarios_sample.json" ]; then
    local scen_count
    scen_count=$(python3 -c 'import json,sys;print(len(json.load(open(sys.argv[1]))["scenarios"]))' "$artdir/scenarios_sample.json" 2>/dev/null || echo 0)
    [ "$scen_count" -ge 4 ] && ok_art=1
  fi

  local ok_cvg=0
  grep -qE 'Coverage: [0-9]+/[0-9]+' "$artdir/bisect_report.txt" 2>/dev/null && ok_cvg=1

  printf 'duration=%s gates: dur=%d art=%d cvg=%d\n' "$dur" "$ok_dur" "$ok_art" "$ok_cvg"
  [ "$ok_dur$ok_art$ok_cvg" = "111" ]
}

global_cvg_from_report() {
  grep -E '^Coverage:' "$1" 2>/dev/null | awk '{print $3}' | tr -d '()%' | head -1
}

# ─── Row runner for random tools (bam / QCheck2 / Monolith-random) ──

run_random_row() {
  # $1=row $2=tool $3=binary $4=source_driver $5=dune_target
  local row="$1" tool="$2" bin="$3" drv="$4" dune_target="$5"
  local artdir="$OUT_DIR/row_${row}_${tool}"
  local ledger_line
  local start_time end_time

  preflight "$row" "$tool" "$bin" "$drv" || {
    ledger_line=$(printf '{"row":%d,"tool":%s,"status":"preflight_failed"}' "$row" "$(json_escape "$tool")")
    local ln; ln=$(jsonl_append "$ledger_line")
    echo "[row $row/5 $tool] preflight failed; ledger=$LEDGER#L$ln"
    return 1
  }

  start_time=$(date +%s)
  ledger_line=$(printf '{"row":%d,"tool":%s,"binary":%s,"binary_md5":%s,"budget_s":%d,"start_time":%d,"status":"started","artifact_dir":%s}' \
    "$row" "$(json_escape "$tool")" "$(json_escape "$bin")" "$(json_escape "$(cat "$artdir/binary.md5")")" \
    "$BUDGET_S" "$start_time" "$(json_escape "$artdir/")")
  local ln; ln=$(jsonl_append "$ledger_line")
  echo "[row $row/5 $tool] starting; ledger=$LEDGER#L$ln  artifacts=$artdir/"

  # Run with bisect_ppx + scenarios sample.  `dune exec
  # --instrument-with bisect_ppx` transparently rebuilds the target
  # with instrumentation on first use.  Target is named by the
  # dune-relative path; BISECT_FILE is honoured by the bisect_ppx
  # runtime at exit.
  rm -rf "$artdir/cov" && mkdir -p "$artdir/cov"
  printf '%s\n' "BISECT_FILE=$artdir/cov/bisect SCENARIOS_SAMPLE_FILE=$artdir/scenarios_sample.json dune exec --instrument-with bisect_ppx $dune_target -- $BUDGET_S $STEP_BUDGET" > "$artdir/cmdline.txt"
  (
    cd "$REPO"
    eval "$(opam env 2>/dev/null)"
    env | grep -E 'STAKING_|BISECT_|SCENARIOS_' > "$artdir/env.txt"
    BISECT_FILE="$artdir/cov/bisect" \
    SCENARIOS_SAMPLE_FILE="$artdir/scenarios_sample.json" \
      dune exec --instrument-with bisect_ppx "$dune_target" -- "$BUDGET_S" "$STEP_BUDGET" \
      > "$artdir/runner_stdout.json" 2> "$artdir/runner_stderr.log"
  )
  # Extract runner_stats.json from stdout JSON
  tail -1 "$artdir/runner_stdout.json" > "$artdir/runner_stats.json"

  end_time=$(date +%s)

  # bisect report
  (
    cd "$REPO"
    eval "$(opam env 2>/dev/null)"
    bisect-ppx-report summary --coverage-path "$artdir/cov" --per-file > "$artdir/bisect_report.txt" 2>&1
    echo "" >> "$artdir/bisect_report.txt"
    bisect-ppx-report summary --coverage-path "$artdir/cov" | grep Coverage >> "$artdir/bisect_report.txt" 2>&1 || true
  )

  # postflight
  local gate_out
  gate_out=$(postflight_gate "$artdir" "$BUDGET_S")
  local status="completed"
  postflight_gate "$artdir" "$BUDGET_S" > /dev/null || status="postflight_failed"

  local dur_s iter eq_cls divs cvg
  dur_s=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["time_s"])' "$artdir/runner_stats.json" 2>/dev/null || echo 0)
  iter=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["iter"])' "$artdir/runner_stats.json" 2>/dev/null || echo 0)
  eq_cls=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["eq_classes"])' "$artdir/runner_stats.json" 2>/dev/null || echo 0)
  divs=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["divergences"])' "$artdir/runner_stats.json" 2>/dev/null || echo 0)
  cvg=$(global_cvg_from_report "$artdir/bisect_report.txt")

  ledger_line=$(printf '{"row":%d,"tool":%s,"binary_md5":%s,"budget_s":%d,"start_time":%d,"end_time":%d,"measured_duration_s":%s,"iter":%s,"eq_classes":%s,"divergences":%s,"source_coverage_global_pct":%s,"artifact_dir":%s,"status":%s}' \
    "$row" "$(json_escape "$tool")" "$(json_escape "$(cat "$artdir/binary.md5")")" \
    "$BUDGET_S" "$start_time" "$end_time" "$dur_s" "$iter" "$eq_cls" "$divs" "${cvg:-null}" \
    "$(json_escape "$artdir/")" "$(json_escape "$status")")
  jsonl_update_last_n "$ln" "$ledger_line"
  echo "[row $row/5 $tool] $gate_out $status"
  echo "             ledger=$LEDGER#L$ln  artifacts=$artdir/"
}

# ─── Row runner for AFL rows (rows 4 and 5) ─────────────────────────

run_afl_row() {
  # $1=row $2=tool_label $3=unseeded(0|1)
  local row="$1" tool="$2" unseeded="$3"
  local bin="$BIN_AFL"
  local drv="$BAKEOFF_DIR/stateful_monolith_afl.ml"
  local artdir="$OUT_DIR/row_${row}_${tool}"
  local ledger_line
  local start_time end_time

  preflight "$row" "$tool" "$bin" "$drv" || {
    ledger_line=$(printf '{"row":%d,"tool":%s,"status":"preflight_failed"}' "$row" "$(json_escape "$tool")")
    local ln; ln=$(jsonl_append "$ledger_line")
    echo "[row $row/5 $tool] preflight failed; ledger=$LEDGER#L$ln"
    return 1
  }

  local env_prefix=""
  if [ "$unseeded" = "1" ]; then env_prefix="STAKING_UNSEEDED=1 "; fi

  start_time=$(date +%s)
  ledger_line=$(printf '{"row":%d,"tool":%s,"binary":%s,"binary_md5":%s,"budget_s":%d,"start_time":%d,"status":"started","artifact_dir":%s,"env":%s}' \
    "$row" "$(json_escape "$tool")" "$(json_escape "$bin")" "$(json_escape "$(cat "$artdir/binary.md5")")" \
    "$BUDGET_S" "$start_time" "$(json_escape "$artdir/")" "$(json_escape "$env_prefix")")
  local ln; ln=$(jsonl_append "$ledger_line")
  echo "[row $row/5 $tool] starting; ledger=$LEDGER#L$ln  artifacts=$artdir/"

  # Seed corpus
  mkdir -p "$SEEDS_DIR"
  [ -s "$SEEDS_DIR/s1" ] || dd if=/dev/urandom of="$SEEDS_DIR/s1" bs=250 count=1 2>/dev/null

  rm -rf "$artdir/afl_out"
  printf '%s\n' "${env_prefix}afl-fuzz -V $BUDGET_S -i $SEEDS_DIR -o $artdir/afl_out -t 30000 -- $bin" > "$artdir/cmdline.txt"
  env | grep -E 'STAKING_|AFL_' > "$artdir/env.txt"
  if [ "$unseeded" = "1" ]; then echo "STAKING_UNSEEDED=1" >> "$artdir/env.txt"; fi

  # Background AFL; capture PID for inflight monitor.  The target
  # binary reads SCENARIOS_SAMPLE_FILE from its environment — afl-fuzz
  # inherits the shell env and passes it through to the target.
  (
    eval "$(opam env 2>/dev/null)"
    env AFL_SKIP_CPUFREQ=1 AFL_NO_UI=1 AFL_NO_AFFINITY=1 AFL_FORKSRV_INIT_TMOUT=120000 \
        AFL_I_DONT_CARE_ABOUT_MISSING_CRASHES=1 \
        SCENARIOS_SAMPLE_FILE="$artdir/scenarios_sample.json" \
        ${env_prefix}afl-fuzz -V "$BUDGET_S" -i "$SEEDS_DIR" -o "$artdir/afl_out" -t 30000 \
        -- "$bin" > "$artdir/afl.log" 2>&1
  ) &
  local afl_pid=$!

  # Inflight monitor
  local poll_interval=60
  local elapsed=0
  while kill -0 "$afl_pid" 2>/dev/null; do
    sleep "$poll_interval"
    elapsed=$((elapsed + poll_interval))
    if [ -r "$artdir/afl_out/default/fuzzer_stats" ]; then
      local rt
      rt=$(awk -F':' '/^run_time/{gsub(/ /,"",$2); print $2}' "$artdir/afl_out/default/fuzzer_stats" 2>/dev/null || echo 0)
      echo "[row $row/5 $tool] inflight: elapsed=${elapsed}s afl_run_time=${rt}s  ledger=$LEDGER#L$ln"
    fi
  done
  wait "$afl_pid" 2>/dev/null || true

  end_time=$(date +%s)

  # Copy fuzzer_stats to artdir top level for gates
  cp "$artdir/afl_out/default/fuzzer_stats" "$artdir/fuzzer_stats" 2>/dev/null || true

  # Replay the corpus through replay_afl_corpus.exe with bisect_ppx.
  # We do NOT set SCENARIOS_SAMPLE_FILE here — the sample was already
  # captured during the afl-fuzz run via the instrumented target
  # itself.  Replay only produces the eq_classes count + bisect
  # coverage of the corpus.
  rm -rf "$artdir/cov" && mkdir -p "$artdir/cov"
  local replay_dune_target="src/proto_alpha/lib_protocol/test/formal/staking/test/bakeoff/replay_afl_corpus.exe"
  (
    cd "$REPO"
    eval "$(opam env 2>/dev/null)"
    # Use `env` so ${env_prefix} VAR=val tokens survive word
    # splitting as env arguments rather than being parsed by the
    # shell as a command name.
    env BISECT_FILE="$artdir/cov/bisect" ${env_prefix}\
      dune exec --instrument-with bisect_ppx "$replay_dune_target" -- \
      "$artdir/afl_out/default/queue" \
      > "$artdir/replay_stdout.json" 2> "$artdir/replay_stderr.log"
  )
  tail -1 "$artdir/replay_stdout.json" > "$artdir/replay_eq_classes.txt"

  (
    cd "$REPO"
    eval "$(opam env 2>/dev/null)"
    bisect-ppx-report summary --coverage-path "$artdir/cov" --per-file > "$artdir/bisect_report.txt" 2>&1
    echo "" >> "$artdir/bisect_report.txt"
    bisect-ppx-report summary --coverage-path "$artdir/cov" | grep Coverage >> "$artdir/bisect_report.txt" 2>&1 || true
  )

  # postflight
  local gate_out
  gate_out=$(postflight_gate "$artdir" "$BUDGET_S")
  local status="completed"
  postflight_gate "$artdir" "$BUDGET_S" > /dev/null || status="postflight_failed"

  local dur_s execs stability cvg corpus_ct eq_cls
  dur_s=$(awk -F':' '/^run_time/{gsub(/ /,"",$2); print $2}' "$artdir/fuzzer_stats" 2>/dev/null || echo 0)
  execs=$(awk -F':' '/^execs_done/{gsub(/ /,"",$2); print $2}' "$artdir/fuzzer_stats" 2>/dev/null || echo 0)
  stability=$(awk -F':' '/^stability/{gsub(/ |%/,"",$2); print $2}' "$artdir/fuzzer_stats" 2>/dev/null || echo 0)
  corpus_ct=$(awk -F':' '/^corpus_count/{gsub(/ /,"",$2); print $2}' "$artdir/fuzzer_stats" 2>/dev/null || echo 0)
  cvg=$(global_cvg_from_report "$artdir/bisect_report.txt")
  eq_cls=$(python3 -c 'import json,sys;print(json.loads(open(sys.argv[1]).read())["eq_classes"])' "$artdir/replay_eq_classes.txt" 2>/dev/null || echo 0)

  ledger_line=$(printf '{"row":%d,"tool":%s,"binary_md5":%s,"budget_s":%d,"start_time":%d,"end_time":%d,"measured_duration_s":%s,"execs_done":%s,"corpus_count":%s,"stability_pct":%s,"eq_classes_replay":%s,"source_coverage_global_pct":%s,"env":%s,"artifact_dir":%s,"status":%s}' \
    "$row" "$(json_escape "$tool")" "$(json_escape "$(cat "$artdir/binary.md5")")" \
    "$BUDGET_S" "$start_time" "$end_time" "$dur_s" "$execs" "$corpus_ct" "$stability" "$eq_cls" \
    "${cvg:-null}" "$(json_escape "$env_prefix")" "$(json_escape "$artdir/")" "$(json_escape "$status")")
  jsonl_update_last_n "$ln" "$ledger_line"
  echo "[row $row/5 $tool] $gate_out $status"
  echo "             ledger=$LEDGER#L$ln  artifacts=$artdir/"
}

# ─── main ────────────────────────────────────────────────────────────

echo "== BENCHMARK_POLICY 1 h bakeoff =="
echo "OUT_DIR=$OUT_DIR  BUDGET_S=$BUDGET_S  STEP_BUDGET=$STEP_BUDGET"
echo "LEDGER=$LEDGER"
# Preserve existing ledger when SKIP_ROWS is set (rerun mode).  Otherwise
# truncate for a fresh full run.
if [ -z "${SKIP_ROWS:-}" ]; then : > "$LEDGER"; fi

BAKEOFF_DUNE_PATH="src/proto_alpha/lib_protocol/test/formal/staking/test/bakeoff"

# SKIP_ROWS: space-separated list of row numbers to skip (e.g. "1 2 3"
# to re-run only the AFL rows).  Empty by default.
should_run() { case " ${SKIP_ROWS:-} " in *" $1 "*) return 1 ;; *) return 0 ;; esac; }

should_run 1 && run_random_row 1 "bam"      "$BIN_BAM"      "$BAKEOFF_DIR/stateful_bam.ml"      "$BAKEOFF_DUNE_PATH/stateful_bam.exe"
should_run 2 && run_random_row 2 "qcheck"   "$BIN_QCHECK"   "$BAKEOFF_DIR/stateful_qcheck.ml"   "$BAKEOFF_DUNE_PATH/stateful_qcheck.exe"
should_run 3 && run_random_row 3 "monolith" "$BIN_MONOLITH" "$BAKEOFF_DIR/stateful_monolith.ml" "$BAKEOFF_DUNE_PATH/stateful_monolith.exe"
should_run 4 && run_afl_row    4 "afl_seeded"   0
should_run 5 && run_afl_row    5 "afl_unseeded" 1

# ─── final summary ───────────────────────────────────────────────────

echo ""
echo "== final summary =="
echo "ledger=$LEDGER"
echo "file tree:"
find "$OUT_DIR" -maxdepth 3 -type f | sort

completed=$(grep -c '"status":"completed"' "$LEDGER" 2>/dev/null || echo 0)
echo ""
if [ "$completed" = "5" ]; then
  echo "TASK DONE: 5/5 rows completed."
  exit 0
else
  echo "TASK NOT DONE: only $completed/5 rows completed.  See ledger for failed rows."
  exit 1
fi
