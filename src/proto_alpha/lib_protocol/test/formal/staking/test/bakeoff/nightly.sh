#!/bin/bash
#
# S3 — nightly Level B bake-off runner.
#
# Runs the two recommended stateful drivers (bam + Monolith-random) at
# the S2-T3 tier (1800 s budget, 100 steps/scenario) sequentially
# and emits one JSON artifact per tool plus a summary.json.  Serial
# execution is deliberate — parallel runs showed CPU contention that
# skews per-tool throughput numbers (see BENCHMARKS.md §S2-T2 first-run
# caveat).
#
# Exit code:
#   0  both tools finished, 0 divergences each
#   1  at least one tool reported divergences > 0 (hard gate)
#   2  a tool crashed or produced no JSON (infra failure)
#
# Usage:
#   nightly.sh [budget_s] [step_budget] [output_dir]
#
# Defaults match BENCHMARKS.md §S2-T3:
#   budget_s    = 1800   (30 min per tool; ~2 h total wall-clock)
#   step_budget = 100
#   output_dir  = /tmp/staking_nightly_<ISO-date>
#
# Invoked from:
#   make -C src/proto_alpha/lib_protocol/test/formal/staking nightly
# or directly from a CI shell.

set -u

BUDGET_S=${1:-1800}
STEP_BUDGET=${2:-100}
OUTPUT_DIR=${3:-/tmp/staking_nightly_$(date +%Y%m%d)}

REPO_ROOT=$(cd "$(dirname "$0")/../../../../../../../.." && pwd)
BAKEOFF_DIR=src/proto_alpha/lib_protocol/test/formal/staking/test/bakeoff

mkdir -p "$OUTPUT_DIR"

echo "=== S3 nightly bake-off ==="
echo "  budget_s    = $BUDGET_S"
echo "  step_budget = $STEP_BUDGET"
echo "  output_dir  = $OUTPUT_DIR"
echo "  repo_root   = $REPO_ROOT"
echo

cd "$REPO_ROOT"

run_tool () {
  local tool=$1
  local exe=$BAKEOFF_DIR/stateful_${tool}.exe
  local json=$OUTPUT_DIR/${tool}.json
  local log=$OUTPUT_DIR/${tool}.log

  echo ">>> $tool: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  if ! opam exec --switch "$REPO_ROOT" -- \
       dune exec "$exe" -- "$BUDGET_S" "$STEP_BUDGET" \
       > "$json" 2> "$log"; then
    echo "!!! $tool: dune exec failed, see $log"
    return 2
  fi
  if ! [ -s "$json" ]; then
    echo "!!! $tool: produced empty JSON, see $log"
    return 2
  fi
  echo "<<< $tool done: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
}

extract () {
  local json=$1
  local key=$2
  python3 -c "import json,sys; d=json.load(open('$json')); print(d['$key'])"
}

STATUS=0
FAILED_TOOLS=()
DIV_TOOLS=()

for tool in bam monolith; do
  if ! run_tool "$tool"; then
    FAILED_TOOLS+=("$tool")
    STATUS=2
  fi
done

echo
echo "=== results ==="
printf "%-18s %-10s %-10s %-14s %-14s\n" "tool" "iter" "scen/s" "eq_classes" "divergences"
printf -- "---------------------------------------------------------------------\n"
for tool in bam monolith; do
  json=$OUTPUT_DIR/${tool}.json
  if [ -s "$json" ]; then
    iter=$(extract "$json" iter)
    sps=$(extract "$json" scen_per_s)
    eqc=$(extract "$json" eq_classes)
    div=$(extract "$json" divergences)
    printf "%-18s %-10s %-10s %-14s %-14s\n" "$tool" "$iter" "$sps" "$eqc" "$div"
    if [ "$div" -gt 0 ]; then
      DIV_TOOLS+=("$tool")
      STATUS=1
    fi
  else
    printf "%-18s %s\n" "$tool" "(no JSON)"
  fi
done

# Emit summary.json for CI artifact collection.
python3 - <<PY > "$OUTPUT_DIR/summary.json"
import json, os, datetime
root = "$OUTPUT_DIR"
out = {
    "date_utc": datetime.datetime.now(datetime.UTC).isoformat(timespec="seconds"),
    "budget_s": $BUDGET_S,
    "step_budget": $STEP_BUDGET,
    "tools": {},
    "status": "pass" if $STATUS == 0 else ("divergence" if $STATUS == 1 else "infra_fail"),
}
for t in ("bam", "monolith"):
    p = os.path.join(root, t + ".json")
    if os.path.exists(p) and os.path.getsize(p) > 0:
        with open(p) as f:
            out["tools"][t] = json.load(f)
print(json.dumps(out, indent=2))
PY

echo
case $STATUS in
  0) echo "=== PASS: bam + Monolith both green (0 divergences) ===" ;;
  1) echo "=== FAIL: divergences observed in: ${DIV_TOOLS[*]} ===" ;;
  2) echo "=== INFRA FAIL: tools that did not produce JSON: ${FAILED_TOOLS[*]} ===" ;;
esac

exit $STATUS
