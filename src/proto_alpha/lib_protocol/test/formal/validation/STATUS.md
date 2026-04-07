# Validation Formal Specification — Status

**Branch**: `zaynah@formal-experiments`
**Date**: 2026-04-07
**Phase**: Complete (4-pass conflict model + per-operation precondition soundness)

## Summary

Eight Rocq theories formalise the `validate.ml` / `apply.ml` **4-pass conflict model**
(consensus, voting, anonymous, manager) **plus per-operation precondition soundness**
for manager fee-payment, voting tally correctness, and nonce-revelation tip crediting.
All theorems are proved without `Admitted` (anonymous theory uses three declared
parameters: `nonce_to_hash`, `revelation_tip`, `revelation_tip_pos` — intentional
abstractions documented below).  Fifteen integration conformance tests pass (C1–C15).

## Goal status

| Goal | Status |
|------|--------|
| 4-pass conflict model (`ValidationTypes.v`) | ✅ zero `Admitted` |
| Soundness proof (`soundness`, `soundness_prefix`) | ✅ `ValidationProofs.v` — zero `Admitted` |
| Semantic characterisation (conflict_iff, extends) | ✅ `ValidationSemantics.v` — zero `Admitted` |
| Manager fee-payment soundness | ✅ `ValidationManagerOp.v` — zero `Admitted` |
| Voting-operation precondition soundness | ✅ `ValidationVotingOp.v` — zero `Admitted` |
| Nonce-revelation precondition soundness | ✅ `ValidationAnonymousOp.v` — 3 declared params |
| Ground-term examples + `Print Assumptions` audit | ✅ `ValidationConsistency.v` — zero axioms |
| Rocq extraction | ✅ `ValidationExtraction.v` |
| OCaml extraction + dune | ✅ `extraction/ValidationTypes.ml` (auto-generated) |
| QCheck PBT suite (6 tests, 7000 iterations) | ✅ all pass |
| Integration conformance tests (C1–C15) | ✅ all pass |

## Proof statistics

| File | Lines | Defs/Lemmas | Admitted |
|------|-------|-------------|---------|
| `ValidationTypes.v` | 372 | ~16 helpers | 0 |
| `ValidationProofs.v` | 524 | 8 | 0 |
| `ValidationSemantics.v` | 210 | ~15 | 0 |
| `ValidationManagerOp.v` | 259 | 7 | 0 |
| `ValidationVotingOp.v` | 251 | 7 | 0 |
| `ValidationAnonymousOp.v` | 274 | 4 | 0 |
| `ValidationConsistency.v` | 140 | 13 examples | 0 |
| `ValidationExtraction.v` | 47 | — | 0 |
| **Total** | **2077** | **~53+** | **0** |

`Print Assumptions` on all key theorems except anonymous-op reports "Closed under
the global context".  Anonymous-op theorems list `nonce_to_hash`, `revelation_tip`,
and `revelation_tip_pos` — these are intentional abstract parameters (see Known gaps).

## Assurance chain

```
validate.mli / apply.mli
  (spec source: interface contracts)
        │
        │  manual abstraction
        ▼
ValidationTypes.v    (abstract model: address=Z, 4-pass conflict_state / apply_state)
        │
        │  Rocq kernel proof-checking
        ▼
ValidationProofs.v   (soundness: co_valid → safe_to_apply)
ValidationSemantics.v (conflict_iff, extends theorems per pass)
ValidationManagerOp.v / ValidationVotingOp.v / ValidationAnonymousOp.v
        │
        │  Rocq extraction (explicit Z→int + vres_result shim)
        ▼
extraction/ValidationTypes.ml  (auto-generated OCaml)
        │
        │  QCheck, 6 properties × 7000 total iterations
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
| C7 | `validate_manager_pre` cond (1): counter correctness | `Counter_in_the_past` | ✅ pass |
| C8 | `validate_manager_pre` cond (2): balance sufficiency | `Balance_too_low` | ✅ pass |
| C9 | `validate_manager_fee_ok`: fee always deducted | balance ≤ balance_before − fee | ✅ pass |
| C10 | `apply_manager_fee` unconditional: fee paid even on content failure | balance = balance_before − fee | ✅ pass |
| C11 | `validate_manager_pre` cond (3): gas announcement | `Block_quota_exceeded` | ✅ pass |
| C12 | `validate_voting_pre` cond (2): period kind | `Wrong_voting_period_kind` | ✅ pass |
| C13 | `validate_voting_pre` cond (1): power > 0 | `Proposals_from_unregistered_delegate` | ✅ pass |
| C14 | `validate_anonymous_pre` cond (1): revelation window | `Too_early_revelation` | ✅ pass |
| C15 | `validate_anonymous_ok`: tip credited | balance > balance_before | ✅ pass |

## Known gaps

- **Signature validity**: `validate.ml` also checks operation signatures; this is
  orthogonal to the three preconditions and not modelled here.
- **Arbitrary-subset soundness**: `soundness_prefix` proves the prefix case; full
  permutation soundness (any subset) would require a commutativity theorem and is
  left as future work.
- **Abstract parameters in anonymous-op**: `nonce_to_hash`, `revelation_tip`, and
  `revelation_tip_pos` are declared as Rocq `Parameter`/`Axiom`.  The spec holds for
  any positive tip and any hash function — this is intentional parametricity, not a
  proof gap.
- **Abstract address space**: `address = Z`; typed Tezos keys (`Slot.t`,
  `Public_key_hash.t`, etc.) are not modelled.
