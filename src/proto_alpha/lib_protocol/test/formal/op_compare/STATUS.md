# op_compare Formal Specification — Status

**Branch**: `zaynah@staking-formal-spec`
**Date**: 2026-04-04
**Phase**: Complete

## Summary

The `op_compare` project is a machine-checked formal model of the
`compare_operation_weight` function from
`src/proto_alpha/lib_protocol/operation_repr.ml`.

All goals have been met:

| Goal | Status |
|------|--------|
| Rocq type model | ✅ done (`OpCmpTypes.v`) |
| Comparison function | ✅ done (`OpCmpFunction.v`) |
| Total-order proof | ✅ done (`OpCmpTotalOrder.v`) — zero `Admitted` |
| Semantic theorems | ✅ done (`OpCmpSemantics.v`) — zero `Admitted` |
| Ground-term examples | ✅ done (`OpCmpConsistency.v`) — all by `reflexivity` |
| Rocq extraction | ✅ done (`OpCmpExtraction.v`) |
| OCaml shim + dune | ✅ done (`extraction/`) |
| QCheck PBT suite | ✅ done (`test/test_op_cmp.ml`) — 8 tests pass |
| Conformance test | ✅ done (`conformance_test/`) — 10 Alcotest tests pass |

## Proof statistics

- **Theories**: 6 `.v` files
- **Theorems / lemmas**: 46+ (total-order: 28; semantics: 18)
- **`Admitted`**: 0
- **Axioms** (via `Print Assumptions`): none beyond Rocq's standard `Classical` axioms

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

## Known gaps

- The model is a manual transcription of `operation_repr.ml`.  Any divergence
  between `operation_repr.ml` and `OpCmpFunction.v` would not be caught
  automatically; a future co-derivation or diff-test could strengthen this link.
