# NAC cross-runtime CI lints

Two structural lints that convert the two review-grounded NAC assumptions
(**A7**, **I-12**) into *enforced* invariants — they fail CI when a kernel change
threatens the property, instead of relying on a periodic manual re-audit. Each is
backed by a machine-checked Creusot spike that proves the guarded shape is
*sufficient*; the lint enforces that the shape is *present*.

| Lint | Assumption | Backing proof | What it guards |
|---|---|---|---|
| `lint-a7.sh` | **A7** — single snapshot root per frame | `nac-creusot-a7-rootguard-spike` (`Proved (5)`) | every `journal.michelson.checkpoint` passes the canonical `context.path()` root; no divergent/new call site |
| `lint-i12.sh` | **I-12** — no user-triggerable 5xx on `serve` | the H6 review (2026-06-14) | the error→status classification surface (both boundaries) + the gateway error-routing allowlist + the `x-tezos-*` header guard |

## Why a lint, not (only) a proof

Both are **review-gated by nature**: A7 is a cross-call-site invariant (which root
each caller passes), and I-12 is a whole-`serve` reachability claim. A per-function
Creusot contract can't quantify over "all call sites in the kernel". The spikes
prove the *local* sufficiency (a guarded checkpoint ⟹ exact revert; the
classification shapes ⟹ user-failures stay 4xx); these lints enforce the
*global* presence of those shapes so a regression is caught mechanically.

## Usage

```bash
# Validate the kernel tree under review (point KERNEL at its etherlink/kernel_latest):
KERNEL=/path/to/tezos/etherlink/kernel_latest contrib/nac-fv/lints/lint-a7.sh
KERNEL=/path/to/tezos/etherlink/kernel_latest contrib/nac-fv/lints/lint-i12.sh
```

Each prints per-check `ok`/`FAIL` lines and exits non-zero on any failure (CI-ready).

> **Target tree.** The lints guard the cross-runtime kernel carrying the A14/A7
> ensure-alias checkpoint and the address-registry routing. They were validated
> **PASS** against `mir-address-registry-no-ff` @ `50b580e061` (the tree audited
> in the 2026-06-14 session). If `KERNEL` is unset they auto-locate
> `../../../etherlink/kernel_latest`; note the `francoisthire/nac-fv` spike
> branch vendors an *older* kernel snapshot, so the auto-located default there
> reports the divergence rather than `PASS` — point `KERNEL` at the tree under
> review (master / the MR branch) in CI.

## What each lint checks

### `lint-a7.sh` — single-root-per-frame
1. Enumerates the production `journal.michelson.checkpoint` call sites (excludes
   the EVM `layered_state` checkpoint and tests).
2. Fails on any site not on the reviewed allowlist (a new checkpoint root in a
   frame can break A7 — `revert_frame` restores only the watermark snapshot,
   `michelson_journal.rs:433-441`).
3. Verifies each allowlisted site passes `&world_state` bound from
   `context.path()` (the canonical single root).

Allowlist (both pass the canonical root): `tezos_execution/src/lib.rs`
(`cross_runtime_transfer`) and `tezosx-tezos-runtime/src/lib.rs` (`ensure_alias`).

**Full discharge:** land the runtime guard in `MichelsonJournal::checkpoint`
(record the open frame's root, reject a divergent one). The spike proves that
guard makes A7 hold by construction; until then this lint enforces the call-site
convention.

### `lint-i12.sh` — no user-triggerable 5xx
1. **Boundary classifiers** (`build_response`, tezos + EVM runtimes): the
   user-shaped failures route to 4xx and there is a single 5xx catch-all.
2. **Gateway routing** (`From<TransferError> for CracError`): exactly the three
   reviewed kernel-internal groups route to `BlockAbort` (→500); every other
   variant hits the `_ => CracError::Operation` catch-all (→400, catchable). A
   new `BlockAbort` arm (a new →500 route) fails the lint → forces I-12 review.
3. **Header guard**: the `x-tezos-*` rejection (`build_http_request`) + the
   `ERR_FORBIDDEN_TEZOS_HEADER` wiring are present (A12: users can't spoof the
   kernel-built headers).

These are exactly the invariants the H6 audit (2026-06-14) relied on to conclude
no user-reachable 5xx exists.

## Negative test (the lints detect drift)

Run against a kernel snapshot that *lacks* the `ensure_alias` checkpoint (e.g. the
vendored spike-branch kernel): `lint-a7.sh` reports the missing/divergent
checkpoint site, and a kernel with an extra `BlockAbort` arm makes `lint-i12.sh`
report the changed arm count. Both exit non-zero — confirming they are not
vacuous.
