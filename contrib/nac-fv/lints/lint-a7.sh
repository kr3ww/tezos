#!/usr/bin/env bash
# LINT-A7 — enforce the single-root-per-frame snapshot discipline (assumption A7).
#
# A7 (NAC dashboard #row-a7): every `journal.michelson.checkpoint` within one EVM
# frame targets the SAME subtree. `MichelsonJournal::checkpoint(from_path)`
# (tezosx-journal/src/michelson_journal.rs) takes the snapshot root as a FREE
# parameter; `revert_frame` restores only the watermark snapshot, so a frame that
# checkpoints two different roots silently keeps the second root's writes on a
# revert. The guard's *sufficiency* is machine-checked
# (nac-creusot-a7-rootguard-spike, Proved (5)): if every checkpoint in a frame
# uses the same root, revert is exact. This lint is the structural enforcement:
# it pins the production michelson-checkpoint call sites and verifies each passes
# the canonical root `context.path()` (no divergent / hard-coded root). A new or
# divergent call site fails CI -> forces review (or motivates the runtime guard).
#
# Usage:  contrib/nac-fv/lints/lint-a7.sh           (auto-locates the kernel)
#         KERNEL=/path/to/etherlink/kernel_latest contrib/nac-fv/lints/lint-a7.sh
set -uo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KERNEL="${KERNEL:-$(cd "$SELF_DIR/../../.." && pwd)/etherlink/kernel_latest}"

fail=0
ok()   { printf '  ok   %s\n' "$*"; }
bad()  { printf '  FAIL %s\n' "$*"; fail=1; }

echo "LINT-A7: single-root-per-frame snapshot discipline"
echo "kernel: $KERNEL"

if [ ! -d "$KERNEL" ]; then
  echo "FAIL: kernel tree not found at $KERNEL (set KERNEL=...)"; exit 2
fi

# --- 1. Enumerate production michelson-journal checkpoint call sites. ---------
# The michelson journal checkpoint is `journal.michelson.checkpoint(host, root)`;
# exclude the EVM layered-state checkpoint and test code.
mapfile -t SITES < <(
  grep -rnE '\.checkpoint\(' \
       "$KERNEL/tezos_execution/src" \
       "$KERNEL/tezosx-tezos-runtime/src" 2>/dev/null \
    | grep -vE 'layered_state|/tests?/|#\[cfg\(test' \
    | grep -vE '^\s*//' )

# Reviewed allowlist: file | exact call expression. Both pass &world_state,
# which is bound from context.path() (verified by check 3 below).
EXPECTED=(
  "tezos_execution/src/lib.rs|.checkpoint(tc_ctx.host, &world_state)"
  "tezosx-tezos-runtime/src/lib.rs|.checkpoint(host, &world_state)"
)

# Normalize found sites to "relpath|trimmed-expr".
declare -a FOUND=()
for line in "${SITES[@]}"; do
  file="${line%%:*}"
  rest="${line#*:}"; expr="${rest#*:}"
  expr="$(echo "$expr" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//')"
  rel="${file#"$KERNEL"/}"
  FOUND+=("$rel|$expr")
done

# --- 2. Every found site must be on the allowlist (no divergent/new site). ----
for f in "${FOUND[@]}"; do
  hit=0
  for e in "${EXPECTED[@]}"; do [ "$f" = "$e" ] && hit=1 && break; done
  if [ "$hit" = 1 ]; then ok "checkpoint site allowlisted: $f"
  else bad "UNREVIEWED michelson checkpoint call site: $f
        -> a new checkpoint root in a frame can break A7. Review the root it
           passes (must be the canonical context.path()) and add it to EXPECTED."
  fi
done

# --- 3. Each allowlisted site must still exist and pass &world_state, and the
#         file must bind world_state from context.path() (the canonical root). --
for e in "${EXPECTED[@]}"; do
  ef="${e%%|*}"; ex="${e#*|}"
  present=0
  for f in "${FOUND[@]}"; do [ "$f" = "$e" ] && present=1 && break; done
  if [ "$present" = 0 ]; then
    bad "expected checkpoint site missing/changed: $ef -> $ex (re-audit A7)"
    continue
  fi
  if grep -qE 'let world_state = .*context\.path\(\)' "$KERNEL/$ef"; then
    ok "world_state bound from context.path() in $ef"
  else
    bad "$ef no longer binds world_state from context.path() -> root may diverge"
  fi
done

echo
if [ "$fail" = 0 ]; then
  echo "LINT-A7: PASS (all michelson checkpoints use the canonical single root)"
else
  echo "LINT-A7: FAIL (see above) — the A7 single-root invariant is at risk"
fi
exit "$fail"
