# Methodology — Validation Formal Specification

## What is being verified

The validation and application pipeline of `validate.ml` / `apply.ml` in
`proto_alpha`.  Specifically:

> **Safety property**: any list of operations that passes `validate_all` can
> always be fully applied — `apply_all` returns `Some` and never fails.

This captures the co-validity contract stated in `validate.mli`:
_"Any subset of a validated block's operations, when pass-ordered, applies
successfully."_

## Abstract model

### Context

The model's `context` exposes only the fields validation reads:
- `balance : address → Z` — spendable balance per account
- `counter : address → Z` — next expected counter per account
- `block_gas_remaining : Z` — remaining block gas budget

### Conflict state

`conflict_state` tracks which operations have been validated, one map per
pass kind, enforcing the no-duplicate constraints (1M, consensus uniqueness,
voting uniqueness, anonymous hash uniqueness).

### Operations

Five constructor kinds (`Op_manager`, `Op_consensus`, `Op_voting`,
`Op_anonymous`, `Op_noop`), carrying only the fields that validation
actually inspects.

### validate_all threads context

Unlike a naïve model where `validate_all` only updates the conflict state,
this model threads **both** `conflict_state` and `context`.  After each
validated operation, `apply_op` is called to update the context — so that
gas and balance checks for later operations reflect what earlier operations
have already consumed.  This is essential for soundness: without threading
the context, the model would accept operation batches that exceed the gas
budget.

## Assurance chain

```
validate.ml / apply.ml (proto_alpha)
        │
        │  manual inspection + docstring reading
        ▼
ValidationTypes.v + ValidationSemantics.v   (abstract Rocq model)
        │
        │  machine-checked proofs (zero Admitted)
        ▼
ValidationProofs.v
  · manager_solvable_stage1_ok
  · validate_op_apply_op
  · validate_all_apply_all   ← main theorem
  · co_valid_apply_all
  · co_valid_permutation
  · validate_all_distinct_sources
        │
        │  Rocq extraction (certified)
        ▼
extraction/validation_model.ml
        │
        │  QCheck PBT (2000 random cases per property)
        ▼
test/test_validation.ml
  · validate→apply agreement
  · solvable ops always validate
  · 1M restriction
  · consensus conflict check
  · distinct-source apply
        │
        │  proto_alpha sign-agreement — Tier 1/2 (requires dev deps)
        ▼
test/proto_check/test_proto_check.ml
  · valid transaction / delegation / origination validate in both
  · 1M same-kind and cross-kind rejected in both
  · insufficient balance rejected in both
  · distinct sources validate in both
  · validate_all implies apply_all in both
  · consensus conflict (duplicate attestation) rejected in both
        │
        │  proto_alpha sign-agreement — Tier 3 (standard build, @runtest)
        ▼
integration/validate/test_formal_conformance.ml
  · all 23 manager sub-kinds: generator-driven, both accept
  · attestation consensus ops: generator-driven, both accept
  · anonymous / evidence / drain ops: generator-driven, both accept
  · 1M restriction: second op rejected by both
```

## Layer descriptions

### Layer 1 — Abstract Rocq model

`ValidationTypes.v` and `ValidationSemantics.v` give concrete,
computable definitions for all relevant concepts.  Types are concrete
enough for extraction and testing, abstract enough to be independent of
protocol encodings.

### Layer 2 — Machine-checked proofs

`ValidationProofs.v` proves the safety property from first principles.
The key insight is the design of `validate_all`: by threading the context
through `apply_op` in lock-step with `apply_all`, the proof of
`validate_all_apply_all` reduces to a one-step induction.

Zero `Admitted` — every lemma is fully proved.

### Layer 3 — Extraction

`ValidationExtraction.v` extracts the model to OCaml (`Z → int`,
`nat → int`).  The extracted code is the same model the proofs reason
about, not a separate implementation.

### Layer 4 — PBT model tests

`test/test_validation.ml` exercises the extracted model with random
inputs.  The main property (`validate_all_implies_apply_all`) is a direct
runtime check of the theorem's conclusion: if `validate_all` succeeds, then
`apply_all` does not fail.

### Layer 5 — Proto-alpha conformance tests

Two tiers of sign-agreement tests check that the extracted model and
`proto_alpha` agree on every operation candidate:

**Tier 1/2** — `test/proto_check/test_proto_check.ml`: 9 hand-crafted
deterministic scenarios (manager ops, 1M restriction, balance, consensus
conflict).  Requires `make build-dev-deps` (installs `alcotest`,
`qcheck-alcotest`).

**Tier 3** — `integration/validate/test_formal_conformance.ml`: exhaustive
generator-driven coverage using `Valid_operations_generators.covalid`.  Covers
all 23 manager sub-kinds, attestation consensus ops, anonymous/evidence/drain
ops, and the 1M duplicate detection.  Part of the standard build and `@runtest`
— no extra dev deps needed.

## Key design decisions

**`validate_all` threads context**: the model updates the context after each
op (via `apply_op`) during validation, matching what `apply_all` does.
This is the only design that makes `validate_all_apply_all` provable without
additional cumulative-gas assumptions.

**Manager two-stage apply**: stage 1 (fee deduction, counter increment, gas
consumption) is always guaranteed by solvability.  Stage 2 (semantic
effects) may fail silently; the context reverts to the stage-1 result.  This
matches `apply.mli`'s contract.

**1M restriction modelled as conflict state**: the `manager_seen` map in
`conflict_state` enforces one-operation-per-manager-per-block.  The
`validate_all_distinct_sources` lemma makes this explicit: all manager
sources in a validated list are pairwise distinct.
