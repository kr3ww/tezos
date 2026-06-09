# op_compare Formal Specification — Status

**Branch**: `zaynah@formal-experiments` (now continued on `zaynah@formal-experiments2`)
**Date**: 2026-06-09 (apparatus retrofit audit; content current through completion 2026-04-04)
**Phase**: Complete (strict total order + semantic hierarchy + conformance)
**Apparatus grade**: **B — legacy-complete (pre-apparatus)**, per the
formal-apparatus `SKILL.md §Conformance grades` amendment (2026-06-09).
Mandatory Grade B bar PASSES: canonical docs present; proof hygiene
mechanically re-verified 2026-06-09 (full rebuild clean; fresh
`Print Assumptions` probe on the 5 total-order theorems → 5 × "Closed
under the global context"; the 6 embedded `OpCmpConsistency.v` audits
also report Closed at compile; 0 `Admitted`/`admit`); `findings/`
ledger added. Recorded-optional artifacts ABSENT by grade: LaTeX spec,
verbatim policy library (apparatus central copies govern),
`coverage_probe.ml`, Monolith-native long tier, `report/BENCHMARKS.md`.
Upgrading any of these is discretionary; see apparatus
`RETROFIT.md §op_compare`.

## Summary

The `op_compare` project is a machine-checked formal model of the
`compare_operation_weight` function from
`src/proto_alpha/lib_protocol/operation_repr.ml`.  All proofs are complete with
**zero admitted proofs** and **no extra axioms**.  All QCheck PBT tests pass.
Ten Alcotest conformance tests verify sign agreement between the extracted model and
the production `Operation.compare`.

## Goal status

| Goal | Status |
|------|--------|
| Type model (`OpCmpTypes.v`) | ✅ zero `Admitted` |
| Comparison function (`OpCmpFunction.v`) | ✅ zero `Admitted` |
| Total-order proof (`OpCmpTotalOrder.v`) | ✅ zero `Admitted` |
| Semantic theorems (`OpCmpSemantics.v`) | ✅ zero `Admitted` |
| Ground-term examples (`OpCmpConsistency.v`) | ✅ all by `reflexivity` |
| Rocq extraction (`OpCmpExtraction.v`) | ✅ |
| OCaml shim + dune (`extraction/`) | ✅ |
| QCheck PBT suite (8 tests) | ✅ all pass |
| Conformance tests (10 Alcotest) | ✅ all pass |

## Proof statistics

| File | Lines | Defs/Lemmas | Admitted |
|------|-------|-------------|---------|
| `OpCmpTypes.v` | 146 | — (definitions) | 0 |
| `OpCmpFunction.v` | 159 | — (definitions) | 0 |
| `OpCmpTotalOrder.v` | 794 | 5 theorems + 35 lemmas | 0 |
| `OpCmpSemantics.v` | 208 | 24 theorems | 0 |
| `OpCmpConsistency.v` | 147 | 17 examples | 0 |
| `OpCmpExtraction.v` | 52 | — | 0 |
| **Total** | **1506** | **~81** | **0** |

`Print Assumptions` reports no axioms beyond the Rocq standard library defaults.

## Assurance chain

```
operation_repr.ml  (OCaml source of truth)
        │
        │  manual transcription
        ▼
OpCmpFunction.v    (Rocq model, definition-level)
        │
        │  Rocq kernel
        ▼
OpCmpTotalOrder.v  (machine-checked: strict total order)
OpCmpSemantics.v   (machine-checked: pass hierarchy + within-pass monotonicity)
OpCmpConsistency.v (ground-term regression tests by reflexivity)
        │
        │  Rocq extraction
        ▼
extraction/OpCmpFunction.ml  (auto-generated OCaml)
        │
        ├── QCheck PBT ──────────────────────────────────────────────────────┐
        │   test/test_op_cmp.ml  (8 random property tests)                   │
        │                                                                     │
        └── Conformance test ──────────────────────────────────────────────── ┘
            conformance_test/test_op_cmp_model_conformance.ml
            Runs BOTH Operation.compare (protocol) AND
            OpCmpFunction.compare_operation_weight (model) on matching inputs
            and asserts sign agreement (10 Alcotest cases)
```

## Conformance tests

| Test | Inputs | Verified | Status |
|------|--------|----------|--------|
| TC1 | consensus vs manager | consensus `Lt` manager (sign agreement) | ✅ pass |
| TC2 | voting vs anonymous | voting `Lt` anonymous (sign agreement) | ✅ pass |
| TC3 | consensus: tier ordering | higher tier wins (sign agreement) | ✅ pass |
| TC4 | consensus: round ordering | higher round wins (sign agreement) | ✅ pass |
| TC5 | consensus: slot ordering | lower slot wins (sign agreement) | ✅ pass |
| TC6 | anonymous: double_consensus vs double_baking | model-only (heavyweight evidence) | ✅ pass |
| TC7 | manager: fee/gas ratio ordering | higher ratio wins (sign agreement) | ✅ pass |
| TC8 | reflexivity | any op `Eq` itself | ✅ pass |
| TC9 | manager: equal ratio | equal ratio `Eq` (sign agreement) | ✅ pass |
| TC10 | consensus: aggregate attestation | aggregate `Lt` preattestation (model-only) | ✅ pass |

## Known gaps

- The model is a manual transcription of `operation_repr.ml`.  Any divergence
  between `operation_repr.ml` and `OpCmpFunction.v` would not be caught
  automatically; a future co-derivation or diff-test could strengthen this link.
