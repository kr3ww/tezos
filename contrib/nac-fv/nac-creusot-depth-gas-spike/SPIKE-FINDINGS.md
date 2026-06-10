# nac-creusot-depth-gas-spike — findings

**Status: Proved (11 files) ✔ — no admits, no `#[trusted]`.**

## What is proven

### NAC-DEPTH (`check_crac_depth`, `headers.rs:108-115`)
- `Ok(())` ⟺ `depth ≤ MAX_CRAC_DEPTH` (= 128; the cap value itself passes —
  matches the unit test at `headers.rs:306-311`).
- The **only** error ever produced is `BadRequest` (proven as an iff with the
  rejection condition). This is the load-bearing clause: `BadRequest` is
  4xx-classified (catchable operation revert), so a regression that switches
  this user-triggerable path to any 5xx-classified variant (`HeaderError`,
  `Custom`, …) — a whole-block abort, the battle-test F-0120/F-0200 DoS class —
  now fails a machine obligation instead of relying on a comment
  (`headers.rs:98-107`).

### NAC-GAS-1 (`gas::convert`, `lib.rs:273-281`)
- **Soundness**: E→T is exactly `gas × 100` with `None` exactly on u64
  overflow; T→E is total floor `gas ÷ 100`; same-runtime is the identity.
- **Loss bound** (T→E): `0 ≤ loss < 100` milligas — truncation never *mints*
  gas and loses strictly less than one EVM gas unit.
- **Exact round-trip** E→T→E: identity whenever the outbound conversion does
  not overflow (an EVM gas limit forwarded to Tezos and reported back is
  undistorted).
- **Monotonicity**: `g1 ≤ g2` ⟹ converted values ordered, and the
  overflow-inversion case (`g1` overflows, `g2` does not) is unreachable.

### NAC-DEPTH — what is NOT closed (mediation)

`check_crac_depth` is proved iff-tight and catchable. But the property a
reader reads — "cross-runtime reentrancy is bounded" — additionally needs
that **every** crossing increments and checks the header. That is a
mediation claim a per-function proof cannot reach, and it has **confirmed
counterexamples** in the battle-test: H-0197/F-0130 (no unified
cross-runtime depth counter — an alternating EVM↔Michelson chain can
exceed the same-runtime 1024 frame reach), plus H-0171/H-1315/H-1467.
Reason category: 🔗 mediation. **Re-verified 2026-06-10 at the pinned
commit 968266fcd8** (prompted by "is master still affected?"): the unified
`X-Tezos-CRAC-Depth` counter EXISTS and is enforced — stamped `inbound+1`
on all 4 gateway paths (`runtime_gateway.rs:403,521,601,693,813`,
`saturating_add`), checked on both runtimes (`tezos/ethereum headers.rs`).
So the mediation is *satisfied by code review* at this commit; H-0197/F-0130
("no unified counter") were on OLDER builds (c08c264f/52e5cf5a12) before
the header existed. Correct badge = **Partial 🔗** (leaf proved + mediation
review-confirmed), NOT Target. A brief Target mis-badge (2026-06-10, from
trusting the stale finding status) was corrected after re-checking the
build. Distinct residual: cap-fires-before-stack-overflow (F-0001/H-1475
class) — a separate property.

### NAC-GAS-2 (model level, 2026-06-10)

The responder bound (`X-Tezos-Gas-Consumed ≤ X-Tezos-Gas-Limit`) and its
consequence, modeled as: Tezos outcomes (tracked success / tracked
failure / **early failure before the tracker starts**), the responder
(current shape ships the `u64::MAX` sentinel on early failures —
battle-test **F-0391**; fixed shape clamps to the limit), and the
gateway's `classify_and_charge` order (charge **before** classifying,
`runtime_gateway.rs:145`).

- **`theorem_gas2_fixed_preserves_catchability`** — with the fixed
  responder and the gateway's own outbound conversion
  (`limit = gas_forwarded × 100`), classification can never flip to
  `OutOfGas`: failures stay catchable reverts, successes are charged
  within budget. This is the **acceptance criterion for the F-0391 fix**.
- **`theorem_f0391_sentinel_loses_catchability`** — with the current
  responder, an early (user-influenceable) Tezos error yields `OutOfGas`
  at the precompile frame for every realistic budget — the catchable
  revert is lost. F-0391, as a machine-checked counterfactual.

Scope caveat: this proves the spec and the fix shape on a **model of the
responder pipeline** — the prod responder (the full `serve` path) still
ships the sentinel; wiring the clamp and re-checking is the upstream fix.

## Fidelity ledger (model → prod deltas)

| # | Delta | Risk |
|---|-------|------|
| P1 | `TezosXRuntimeError` `String` payloads dropped (`format!` unsupported) | none for these properties: the gateways' 4xx/5xx classification reads the variant, never the message |
| P2 | derives / `thiserror` / encoding attributes dropped | no semantics |
| P3 | lemma harness rebuilds `RuntimeId` by match instead of `Copy` | lemma-internal only; `convert` itself takes its arguments as in prod |

`EVM_GAS_TO_MILLIGAS = 100` is recopied as a literal; if `tezosx-constants`
changes it, the loss-bound/round-trip statements rescale automatically (they
are stated against the constant), but the recopy must be refreshed.

## Notes

- Pearlite `let` bindings inside match arms work (`let loss = …;` in the
  loss-bound ensures).
- `checked_mul` has a creusot-std contract; the overflow iff came out for
  free.
- Whole spike proved first-shot — the pure value layer is exactly as cheap
  as the spec's § 6 (M0/M1) predicted.
