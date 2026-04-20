#!/bin/sh

# SPDX-License-Identifier: MIT
# SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>

# Run npm audit on changed package-lock.json files to detect critical
# vulnerabilities. In scheduled pipelines (no MR context), audit all
# known directories as a fallback.
#
# TODO: Several places in the repository run `npm install` (or
# `pnpm install`) without enforcing a lock file, which is a supply-chain
# risk. They should be migrated to `npm ci` (or `pnpm install
# --frozen-lockfile`) so that builds are reproducible and pinned to
# audited versions. Affected locations:
#
#   1. tezt/tests/cloud/tezlink.ml (lines ~503, 532, 603)
#      Runs bare `npm install` to build the Tezlink faucet/bridge.
#      Fix: add package-lock.json files to the Tezlink sub-projects
#      and switch to `npm ci`.
#
#   2. tezt/lib_cloud/dockerfiles/tezlink.Dockerfile (line ~88)
#      Runs `pnpm install` without `--frozen-lockfile`.
#      Fix: add `--frozen-lockfile` and ensure a pnpm-lock.yaml is
#      committed.
#
#   3. etherlink/kernel_latest/benchmarks/Dockerfile (line ~32)
#      Runs `npm install --omit=optional` even though a
#      package-lock.json exists in that directory.
#      Fix: replace with `npm ci --omit=optional`.
#
#   4. scripts/install_build_deps.js.sh (line ~78)
#      Uses `npm ci` in CI but falls back to `npm install` locally.
#      Fix: always use `npm ci` when a package-lock.json is present.
#
#   5. src/rust_deps/wasmer-3.3.0/Makefile (line ~405)
#      Vendored code runs `npm install || true`.
#      Fix: low priority (vendored), but ideally switch to `npm ci`.

set -eu

if [ -n "${TRACE:-}" ]; then set -x; fi

# Directories to audit in scheduled pipelines (no MR context).
ALL_DIRS="
  contrib/ai-simulator
  etherlink/kernel_latest/benchmarks
  etherlink/tezt/tests/evm_kernel_inputs
  images/ci/e2etest
  images/ci/datadog
  src/rust_deps/wasmer-3.3.0/lib/wasi-web
"

# Returns the list of directories containing changed package-lock.json
# files, one per line.
changed_dirs() {
  # shellcheck source=scripts/ci/gitlab_mr_environment.sh
  . ./scripts/ci/gitlab_mr_environment.sh

  merge_base=$(./scripts/ci/git_merge_base.sh \
    "${TEZOS_CI_MR_TARGET}" "${TEZOS_CI_MR_HEAD}")

  git diff --name-only "${merge_base}" "${TEZOS_CI_MR_HEAD}" \
    -- '**/package-lock.json' |
    while IFS= read -r f; do dirname "$f"; done
}

# Determine which directories to audit.
if [ -n "${CI_MERGE_REQUEST_TARGET_BRANCH_NAME:-}" ] ||
  [ -n "${CI_MERGE_REQUEST_TARGET_BRANCH_SHA:-}" ]; then
  dirs=$(changed_dirs)
else
  echo "No merge request context detected; auditing all known directories."
  dirs=$ALL_DIRS
fi

if [ -z "$dirs" ]; then
  echo "No package-lock.json changes detected. Nothing to audit."
  exit 0
fi

# Parse the npm audit summary line into key=value counts.
# Input:  "18 vulnerabilities (2 low, 3 moderate, 9 high, 4 critical)"
# Output: "critical=4 high=9 moderate=3 low=2"
# Input:  "found 0 vulnerabilities"
# Output: "critical=0 high=0 moderate=0 low=0"
parse_counts() {
  summary_line=$1
  critical=0
  high=0
  moderate=0
  low=0
  case "$summary_line" in
  *critical*) critical=$(echo "$summary_line" | sed -n 's/.* \([0-9]*\) critical.*/\1/p') ;;
  esac
  case "$summary_line" in
  *high*) high=$(echo "$summary_line" | sed -n 's/.* \([0-9]*\) high.*/\1/p') ;;
  esac
  case "$summary_line" in
  *moderate*) moderate=$(echo "$summary_line" | sed -n 's/.* \([0-9]*\) moderate.*/\1/p') ;;
  esac
  case "$summary_line" in
  *" low"*) low=$(echo "$summary_line" | sed -n 's/.* \([0-9]*\) low.*/\1/p') ;;
  esac
  echo "critical=${critical} high=${high} moderate=${moderate} low=${low}"
}

results=""
has_failure=0
for dir in $dirs; do
  if [ ! -f "${dir}/package-lock.json" ]; then
    results="${results}
SKIP ${dir} -"
    continue
  fi

  echo "--- npm audit: ${dir} ---"
  audit_exit=0
  audit_output=$(npm audit --audit-level=critical --prefix "${dir}" 2>&1) || audit_exit=$?

  echo "$audit_output"

  # Extract the summary line from npm audit output.
  summary_line=$(echo "$audit_output" | grep -E '[0-9]+ vulnerabilities \(' || echo "found 0 vulnerabilities")
  counts=$(parse_counts "$summary_line")

  if [ "$audit_exit" -ne 0 ]; then
    results="${results}
FAIL ${dir} ${counts}"
    has_failure=1
  else
    results="${results}
PASS ${dir} ${counts}"
  fi
done

# Print the summary.
# Format: STATUS directory critical=N high=N moderate=N low=N
echo ""
echo "========================================"
echo "  npm audit summary"
echo "========================================"
echo "$results" | while IFS= read -r line; do
  [ -z "$line" ] && continue
  echo "$line"
done
echo "========================================"

if [ "$has_failure" -ne 0 ]; then
  exit 1
fi
