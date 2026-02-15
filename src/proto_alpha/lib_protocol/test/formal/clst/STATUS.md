# CLST Formal Specification — Status Report

## Summary

The CLST formal specification provides machine-checked proofs of key
contract properties and a property-based test infrastructure for
validating the implementation against the certified model. The formal
proofs are complete. The implementation conformance tests are ready to
activate once the proto_alpha implementation supports variable-rate
operations.

## Completed

### Rocq Formal Proofs

All `.v` files compile under Rocq 9.1. There are **zero Admitted proofs**
and no introduction of `False` in hypotheses. The only axiom is
`cycle_length_pos` in `Celestez.v`, asserting that the cycle length is a
positive natural (a parameter constraint, not a logical assumption).

**Level 1 (1:1 exchange rate):**
- Deposit, redeem, and transfer batch state transitions specified
- Conservation preservation: 3 theorems (deposit, redeem, transfer)
- Total supply preservation: 1 theorem (transfer)
- Balance delta correctness: 2 theorems (deposit, redeem)
- Non-negativity preservation: 4 theorems (deposit, redeem, single transfer, batch)

**Full model (variable R = L/S):**
- All 7 transitions specified: deposit, redeem, finalize, release, reward, slash, transfer
- Conservation preservation: 7 theorems (one per transition)
- Non-negativity preservation: 7 theorems (one per transition, with appropriate preconditions)
- Zero-supply floor preservation: 7 theorems (one per transition)
- Exchange rate properties: reward increases R, deposit preserves R (exact division)
- Frozen accounting: redeem-frozen correspondence, finalize accounting

**White-paper spec (Celestez.v):**
- Abstract spec in Q rationals with small-step semantics
- state_wf preservation for deposit, reward, redeem, slash

**Refinement proofs:**
- Level 1 correctly specializes Celestez at R = 1 (deposit and redeem)
- Full model correctly implements Celestez for all transitions (deposit, redeem, reward, slash, finalize, release)

### Extraction

- Level 1 model extracted to `extraction/clst_model.ml`
- Full model extracted to `extraction/clst_full_model.ml`
- Arithmetic shims mapping Rocq Z to OCaml Int64

### Property-Based Tests

**25 tests total, all passing:**

- 6 Level 1 tests (conservation, non-negativity, deposit scenarios, transfer supply, redeem errors, commutativity)
- 19 full-model tests organized in 5 groups:
  - A. Core invariants (3): conservation, non-negativity, zero-supply floor
  - B. Transition specifics (5): reward, slash pool, slash frozen, finalize/release, transfer
  - C. Variable R mechanics (4): deposit minting, redeem tez value, rate preservation, rounding
  - D. Lifecycle (4): 1:1 roundtrip, full lifecycle, slash+frozen, supply drain
  - E. Edge cases (3): large values, genesis deposit, finalize idempotency

### Test Infrastructure

- `BACKEND` module type abstracting state transitions behind a uniform interface
- `Model_backend`: wraps the extracted Rocq model
- `Make_product` functor: runs two backends in parallel, comparing snapshots at every step
- `Make_tests(B : BACKEND)` functor: all 19 tests parameterized by backend
- Snapshot-based observers (`snap_get_balance`, `snap_get_frozen`) for backend-agnostic state inspection

## Remaining Work

### 1. Proto_alpha Implementation

The actual Tezos protocol implementation (`proto_alpha`) needs to be
updated to support the full whitepaper mechanics:

- **Variable exchange rate**: Deposit and redeem using R = L/S instead of 1:1
- **Staking rewards**: L += delta at cycle boundary
- **Slashing**: L -= p*L, F[k] -= p*F[k] for all frozen buckets
- **Frozen/finalize/release lifecycle**: Cycle-based settlement of redeemed tez

### 2. Implementation Backend (`Impl_backend`)

Write a `BACKEND` module wrapping the proto_alpha implementation:

- Initialize a proto_alpha sandbox context
- Route `full_op` calls to the actual protocol entry points
- Extract `full_snapshot` from protocol storage (balances, total_supply, pool_tez, frozen map, finalizable)

### 3. Activate Conformance Testing

Once `Impl_backend` exists, uncomment one line in `test_clst_full_model.ml`:

```ocaml
module Conformance_tests =
  Make_tests (Make_product (Model_backend) (Impl_backend))
```

This instantly turns all 19 property tests into conformance tests that
verify model-implementation agreement at every step, with no additional
test code required.

## Build Instructions

**Prerequisites:** opam switch `rocq` with OCaml 4.14.2 and Rocq 9.1.0.

```bash
# Compile Rocq proofs
cd src/proto_alpha/lib_protocol/test/formal/clst
opam exec --switch rocq -- make

# Run full-model tests (19 tests)
cd src/proto_alpha/lib_protocol/test/formal
opam exec --switch rocq -- dune exec clst/test/test_clst_full_model.exe

# Run Level 1 tests (6 tests)
opam exec --switch rocq -- dune exec clst/test/test_clst_model.exe
```
