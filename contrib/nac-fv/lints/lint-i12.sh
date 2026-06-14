#!/usr/bin/env bash
# LINT-I12 — guard the "no user-triggerable 5xx" DoS classification (assumption I-12).
#
# I-12 (NAC dashboard #inv-class-review): every user-reachable `serve` path
# returns <= 4xx; no user input drives the gateway to a 5xx (a 5xx aborts the
# whole block -> a DoS lever for NAC-CLASS / NAC-ATOM-4 / NAC-DEPTH). The
# coverage is a review claim, not a theorem (the entry surface is bounded but
# spans the whole engine). This lint pins the *classification surface* so a
# regression that opens a user-reachable 5xx fails CI. Audited 2026-06-14 (audit
# hole H6): the candidate sites are A12-dispositioned / 404-guarded / route via
# GatewayError -> CracError::Operation -> BadRequest(400). This lint locks that in.
#
# It checks the THREE structural invariants the H6 review depended on:
#   (1) both boundary classifiers (`build_response`, tezos + EVM runtimes) keep
#       routing user-shaped failures to 4xx with a single 5xx catch-all;
#   (2) `From<TransferError> for CracError` routes only the reviewed kernel-
#       internal variants to `BlockAbort` (->500) and EVERYTHING ELSE to the
#       catchable `Operation` (->400) catch-all — so a new gateway error variant
#       defaults to 400, not block-abort;
#   (3) the `x-tezos-*` header guard is present (blocks user header spoofing,
#       the A12 mechanism that keeps the kernel-built headers trustworthy).
#
# Usage:  contrib/nac-fv/lints/lint-i12.sh
#         KERNEL=/path/to/etherlink/kernel_latest contrib/nac-fv/lints/lint-i12.sh
set -uo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
KERNEL="${KERNEL:-$(cd "$SELF_DIR/../../.." && pwd)/etherlink/kernel_latest}"

fail=0
ok()  { printf '  ok   %s\n' "$*"; }
bad() { printf '  FAIL %s\n' "$*"; fail=1; }
need() { # need <file> <literal> <description>
  if grep -qF "$2" "$1"; then ok "$3"; else bad "$3 — missing in ${1#"$KERNEL"/}: $2"; fi
}

echo "LINT-I12: no user-triggerable 5xx on the serve paths"
echo "kernel: $KERNEL"
[ -d "$KERNEL" ] || { echo "FAIL: kernel tree not found at $KERNEL (set KERNEL=...)"; exit 2; }

TZ_RT="$KERNEL/tezosx-tezos-runtime/src/lib.rs"
EVM_RT="$KERNEL/tezosx-ethereum-runtime/src/lib.rs"
ENSH="$KERNEL/tezos_execution/src/enshrined_contracts.rs"

# --- (1) boundary classifiers keep the 4xx allowlist + single 5xx catch-all ---
echo "[1] boundary classifiers (build_response)"
need "$TZ_RT" "TezosXRuntimeError::BadRequest(msg)"        "tezos: BadRequest -> 4xx"
need "$TZ_RT" "TezosXRuntimeError::NotFound(msg)"          "tezos: NotFound -> 4xx"
need "$TZ_RT" "TezosXRuntimeError::MethodNotAllowed(msg)"  "tezos: MethodNotAllowed -> 4xx"
need "$TZ_RT" "StatusCode::INTERNAL_SERVER_ERROR"          "tezos: a single 5xx catch-all exists"
need "$EVM_RT" "StatusCode::BAD_REQUEST"                   "evm: user-shaped failures -> 4xx"
need "$EVM_RT" "StatusCode::INTERNAL_SERVER_ERROR"         "evm: a single 5xx catch-all exists"

# --- (2) From<TransferError> for CracError: BlockAbort allowlist + Operation default
echo "[2] gateway error routing (From<TransferError> for CracError)"
BLOCK="$(awk '/impl From<TransferError> for CracError/{f=1} f{print} f&&/^}/{exit}' "$ENSH")"
if [ -z "$BLOCK" ]; then
  bad "could not locate 'impl From<TransferError> for CracError' in ${ENSH#"$KERNEL"/}"
else
  # Catch-all must route unknown variants to the CATCHABLE (400) channel.
  if printf '%s\n' "$BLOCK" | grep -qF "_ => CracError::Operation(e)"; then
    ok "unknown gateway errors default to CracError::Operation (-> 400)"
  else
    bad "missing '_ => CracError::Operation(e)' catch-all — a new variant could default to 500"
  fi
  # Exactly the reviewed kernel-internal variants route to BlockAbort (-> 500).
  n_block="$(printf '%s\n' "$BLOCK" | grep -cF 'CracError::BlockAbort(format!')"
  if [ "$n_block" -eq 3 ]; then
    ok "exactly 3 BlockAbort arms (the reviewed kernel-internal groups)"
  else
    bad "BlockAbort arm count changed: $n_block (expected 3) — a new ->500 route needs I-12 review"
  fi
  # Each allowlisted kernel-internal variant must still be present (non-user-input).
  for v in FailedToApplyBalanceChanges FailedToAllocateDestination \
           FailedToFetchDestinationAccount FailedToFetchContractCode \
           FailedToFetchContractStorage FailedToFetchDestinationBalance \
           FailedToFetchSenderBalance FailedToUpdateContractStorage \
           FailedToUpdateDestinationBalance FailedToComputeBalanceUpdate \
           EnshrinedViewDispatchAbort AddressRegistryAbort; do
    if printf '%s\n' "$BLOCK" | grep -qF "$v"; then ok "BlockAbort allowlist: $v"
    else bad "BlockAbort allowlist variant missing: $v (routing changed — re-audit I-12)"; fi
  done
fi

# --- (3) x-tezos-* header guard (A12: user cannot spoof kernel-built headers) --
echo "[3] x-tezos-* header guard"
need "$ENSH" 'eq_ignore_ascii_case(b"x-tezos-")' "user x-tezos-* headers are rejected"
need "$ENSH" "ERR_FORBIDDEN_TEZOS_HEADER"        "the forbidden-header error is wired"

echo
if [ "$fail" = 0 ]; then
  echo "LINT-I12: PASS (classification surface intact — no user-reachable 5xx opened)"
else
  echo "LINT-I12: FAIL (see above) — a change may have opened a user-triggerable 5xx"
fi
exit "$fail"
