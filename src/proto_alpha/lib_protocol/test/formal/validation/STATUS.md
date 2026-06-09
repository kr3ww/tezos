# Validation Formal Specification — Status

**Branch**: `zaynah@formal-experiments` (now continued on `zaynah@formal-experiments2`)
**Date**: 2026-06-09 (apparatus retrofit audit; content current through completion 2026-04-11)
**Phase**: Complete — zero `Admitted`, zero axioms (context/conflict_state split model)
**Apparatus grade**: **B — legacy-complete (pre-apparatus)**, per the
formal-apparatus `SKILL.md §Conformance grades` amendment (2026-06-09).
Mandatory Grade B bar PASSES: canonical docs present; proof hygiene
mechanically re-verified 2026-06-09 (full rebuild clean; fresh
`Print Assumptions` probe on the 16 audited theorems → 16 × "Closed
under the global context"; 0 `Admitted`/`admit` in `theories/`);
`findings/` ledger added. Retrofit hygiene actions 2026-06-09: the three
SUPERSEDED non-compiling reference theories (carrying the pre-V19
`Parameter`/`Axiom` declarations) moved `theories/` →
`history/superseded/` so mechanical greps over `theories/` see only the
certified surface; stale "soundness Admitted" header comment in
`ValidationProofs.v` corrected (soundness/soundness_prefix are Qed since
V19/V20). Recorded-optional artifacts ABSENT by grade: LaTeX spec,
verbatim policy library (apparatus central copies govern),
`coverage_probe.ml`, Monolith-native long tier, `report/BENCHMARKS.md`.
Upgrading any of these is discretionary; see apparatus
`RETROFIT.md §validation`.

## Summary

Five Rocq theories formalise the **context/conflict_state split model** covering
all nine operation kinds processed by `validate.ml` / `apply.ml`: attestation,
proposals, ballot, nonce revelation, activation, double-evidence, transaction,
delegation, origination, and noop.

The model mirrors the real protocol architecture:
- `validate_op ctx cs op : vres conflict_state` — reads `ctx` (immutably) for
  precondition checks; reads/writes `cs` for conflict detection and gas accounting
- `apply_op ctx op : option context` — reads/writes `ctx`; never touches `cs`

The core lemma `validate_apply_step_agree` proves that for every op kind, if
`validate_op` accepts an operation then `apply_op` also accepts it — a genuine
cross-function agreement proof for all 10 branches (9 op kinds + OpNoop).

`soundness` (co_valid → safe_to_apply for a full sequence) is proved via the
keystone lemma `apply_op_ctx_cond`, which establishes four monotonicity/freshness
conditions after each `apply_op` step, enabling `validate_all_ctx_lift` to carry
validation across the evolving context sequence.

Sixteen QCheck PBTs pass.  `Print Assumptions validate_apply_step_agree` and
`Print Assumptions soundness` both report "Closed under the global context" —
no axioms, no declared parameters.

## Goal status

| Goal | Status |
|------|--------|
| ctx/cs split model — 9 op kinds, `context` + `conflict_state` (`ValidationTypes.v`) | ✅ zero `Admitted` |
| Single-op soundness (`validate_apply_step_agree`, `soundness_step`) | ✅ `ValidationProofs.v` — proved |
| Sequence soundness (`soundness`, `soundness_prefix`) | ✅ `ValidationProofs.v` — proved |
| Semantic characterisation (conflict_iff, accounting) | ✅ `ValidationSemantics.v` — zero `Admitted` |
| Ground-term examples + `Print Assumptions` audit | ✅ `ValidationConsistency.v` — zero axioms |
| Rocq extraction | ✅ `ValidationExtraction.v` |
| OCaml extraction + dune | ✅ `extraction/ValidationTypes.ml` (auto-generated) |
| QCheck PBT suite (16 tests, ~16 000 iterations) | ✅ all pass |
| Integration conformance tests (C1–C15) | ✅ all pass |

## Proof statistics

| File | Lines | Defs/Lemmas | Admitted |
|------|-------|-------------|---------|
| `ValidationTypes.v` | 792 | ~35 helpers + ok-lemmas | 0 |
| `ValidationProofs.v` | ~340 | 9 | 0 |
| `ValidationSemantics.v` | 484 | ~36 | 0 |
| `ValidationConsistency.v` | 444 | ~16 examples | 0 |
| `ValidationExtraction.v` | 63 | — | 0 |
| **Active total** | **~2120** | **~96** | **0** |
| (superseded reference files, not compiled) | | | |
| `ValidationManagerOp.v` | 284 | 7 | — |
| `ValidationVotingOp.v` | 251 | 7 | — |
| `ValidationAnonymousOp.v` | 283 | 4 | — |

`Print Assumptions validate_apply_step_agree` and `Print Assumptions soundness`
both report "Closed under the global context" — zero axioms, zero Admitted.

## Assurance chain

```
validate.mli / apply.mli
  (spec source: interface contracts — all 9 operation kinds)
        │
        │  manual abstraction
        ▼
ValidationTypes.v
   context (persistent blockchain state):
     balances, counters, attesting_power, vote_yay, vote_nay, vote_pass,
     allocated, delegates
   conflict_state (per-block transient):
     consensus_seen, proposals_seen, ballots_seen, nonces_seen,
     activation_seen, denounced_seen, manager_seen, block_gas
   9 op kinds + OpNoop (all fields as boolean flags / integer parameters)
   validate_op ctx cs op : vres conflict_state  (reads ctx, writes cs)
   apply_op    ctx op    : option context        (reads/writes ctx)
        │
        │  Rocq kernel proof-checking
        ▼
ValidationProofs.v
   apply_op_ctx_cond          (4 monotonicity/freshness conds after apply_op) ← proved
   validate_apply_step_agree  (10 branches — 9 op kinds + OpNoop) ← proved
   soundness_step             (first op of co_valid list applies)  ← proved
   validate_all_ctx_lift      (validate_all lifts across evolved ctx) ← proved
   validate_all_prefix        (prefix of validating concat validates)
   soundness                  (co_valid ctx cs ops → safe_to_apply ctx ops) ← proved
   soundness_prefix           (prefix of co-valid is safe)                  ← proved
ValidationSemantics.v
   conflict_iff theorems ×7   (attestation, proposals, ballot, nonce,
                                activation, double-evidence, transaction/manager)
   accounting theorems ×7+    (fee, counter, gas, power, tally, tip, slashing)
ValidationConsistency.v
   ground-term examples for all 9 op kinds (reflexivity)
        │
        │  Rocq extraction (explicit Z→int + vres_result shim + Z.max)
        ▼
extraction/ValidationTypes.ml  (auto-generated OCaml)
        │
        │  QCheck, 16 properties × ~16 000 total iterations
        ▼
test/test_validation_model.ml  (standalone PBT)

test/integration/test_validation_conformance.ml  (C1–C15)
        ^
        └── calls production validate.ml / apply.ml
```

## Conformance tests

| Test | Formal model ref | Protocol error | Status |
|------|-----------------|----------------|--------|
| C1 | `ex_two_distinct_managers` | — (succeeds) | ✅ pass |
| C2 | `ex_duplicate_manager` | `Manager_restriction` | ✅ pass |
| C3 | `soundness_prefix` | — (succeeds) | ✅ pass |
| C4 | `ex_duplicate_consensus` | `Conflicting_consensus_operation` | ✅ pass |
| C5 | `ex_duplicate_voting` | `Conflicting_proposals` | ✅ pass |
| C6 | `ex_duplicate_anonymous` | `Conflicting_nonce_revelation` | ✅ pass |
| C7 | counter correctness | `Counter_in_the_past` | ✅ pass |
| C8 | balance sufficiency | `Balance_too_low` | ✅ pass |
| C9 | fee always deducted | balance ≤ balance_before − fee | ✅ pass |
| C10 | fee paid even on content failure | balance = balance_before − fee | ✅ pass |
| C11 | gas announcement | `Block_quota_exceeded` | ✅ pass |
| C12 | voting period kind | `Wrong_voting_period_kind` | ✅ pass |
| C13 | voting power > 0 | `Proposals_from_unregistered_delegate` | ✅ pass |
| C14 | revelation window | `Too_early_revelation` | ✅ pass |
| C15 | tip credited | balance > balance_before | ✅ pass |

## Known gaps

- **Typed addresses**: model uses `address = Z`; typed Tezos keys (`Slot.t`,
  `Public_key_hash.t`, etc.) are not modelled.
- **Arbitrary-subset soundness**: `soundness_prefix` proves the prefix case; full
  permutation soundness (any subset) would require a commutativity theorem and is
  left as future work.
- **Content semantics**: transaction/origination/delegation *content* post-conditions
  (contract code execution, storage, originated contract state) are not modelled;
  only the fee-payment and conflict-detection layers are covered.
