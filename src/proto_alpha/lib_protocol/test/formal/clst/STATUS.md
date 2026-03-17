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
and no introduction of `False` in hypotheses. The development is
**fully axiom-free**: `Print Assumptions` on all key theorems returns
"Closed under the global context". The axiom `cycle_length_pos` is
declared in `Celestez.v` but is never referenced by any proof.

**Level 1 (1:1 exchange rate):**
- Deposit, redeem, and transfer batch state transitions specified
- Conservation preservation: 3 theorems (deposit, redeem, transfer)
- Total supply preservation: 1 theorem (transfer)
- Balance delta correctness: 2 theorems (deposit, redeem)
- Non-negativity preservation: 4 theorems (deposit, redeem, single transfer, batch)

**Full model (variable R = L/S):**
- All 11 transitions specified: deposit, redeem, finalize, release, reward, slash, transfer (allowance-aware), approve, update_operator, export_ticket, import_ticket
- Conservation preservation: 11 theorems (one per transition); conservation invariant is `total_supply = ledger_sum + tickets`
- Non-negativity preservation: 11 theorems (one per transition, with appropriate preconditions)
- Zero-supply floor preservation: 11 theorems (one per transition)
- Exchange rate properties: reward increases R, deposit preserves R (exact division)
- Frozen accounting: redeem-frozen correspondence, finalize accounting
- Allowance model: FA2.1 operators (`None` = infinite, `Some n` = finite allowance); `check_and_consume_allowance` helper with correctness lemmas
- Ticket accounting: `export_ticket` burns from ledger, increases `fst_tickets`; `import_ticket` does the reverse

**FA2.1 compliance (`CLSTFA2_1.v`):**
- `FA2_1_compliant` record type encoding all FA2.1 behavioral obligations as Propositions
- `clst_is_fa2_1_compliant`: ∀ st, full_well_formed st → FA2_1_compliant st
- Proved properties: transfer permission (fails without allowance), balance debit/credit correctness, finite allowance consumption, infinite operator semantics, update_operator correctness, ticket round-trip, supply invariance, non-negativity

**White-paper spec (Celestez.v):**
- Abstract spec in Q rationals with small-step semantics
- state_wf preservation for deposit, reward, redeem, slash

**Refinement proofs:**
- Level 1 correctly specializes Celestez at R = 1 (deposit and redeem)
- Full model correctly implements Celestez for all transitions (deposit, redeem, reward, slash, finalize, release)

**Soundness checks (`CLSTConsistency.v`):**
- `spec_is_inhabited`: the empty storage witnesses `full_well_formed`, ruling out vacuous theorems
- `fa2_1_is_inhabited`: the empty storage witnesses `full_well_formed ∧ FA2_1_compliant`, ruling out vacuous FA2.1 theorems
- `cycle_length_pos_is_satisfiable`: `(1 > 0)%nat` confirms the declared axiom cannot introduce inconsistency
- `Print Assumptions` on `clst_is_fa2_1_compliant`, `full_transfer_preserves_conservation`, `spec_is_inhabited`, and `fa2_1_is_inhabited` all return **"Closed under the global context"** — the entire development depends on zero axioms

### Extraction

- Level 1 model extracted to `extraction/clst_model.ml`
- Full model extracted to `extraction/clst_full_model.ml`
- Arithmetic shims mapping Rocq Z to OCaml Int64

### Property-Based Tests

**26 tests total, all passing:**

- 6 Level 1 tests (conservation, non-negativity, deposit scenarios, transfer supply, redeem errors, commutativity)
- 20 full-model tests organized in 7 groups:
  - A. Core invariants (3): conservation (`ledger_sum + tickets = total_supply`), non-negativity, zero-supply floor
  - B. Transition specifics (5): reward, slash pool, slash frozen, finalize/release, transfer
  - C. Variable R mechanics (4): deposit minting, redeem tez value, rate preservation, rounding
  - D. Lifecycle (4): 1:1 roundtrip, full lifecycle, slash+frozen, supply drain
  - E. Edge cases (3): large values, genesis deposit, finalize idempotency
  - F. Allowances (3): approve+transfer, operator transfer, unapproved-transfer fails
  - G. Tickets (4): export specifics, import specifics, export/import roundtrip, ticket conservation

### Test Infrastructure

- `BACKEND` module type abstracting state transitions behind a uniform interface
- `Model_backend`: wraps the extracted Rocq model
- `Make_product` functor: runs two backends in parallel, comparing snapshots at every step
- `Make_tests(B : BACKEND)` functor: all 20 full-model tests parameterized by backend
- Snapshot-based observers (`snap_get_balance`, `snap_get_frozen`) for backend-agnostic state inspection

## Remaining Work

### 1. Proto_alpha Implementation

The following entrypoints are already implemented in proto_alpha:
- Frozen/finalize/release lifecycle ✓
- FA2.1 allowances (approve, update_operators) ✓
- Tickets (export_ticket, import_ticket, import_ticket_from_implicit) ✓

The following whitepaper mechanics are still missing:

- **Variable exchange rate**: Deposit and redeem using R = L/S instead of 1:1
- **Staking rewards**: L += delta at cycle boundary
- **Slashing**: L -= p*L, F[k] -= p*F[k] for all frozen buckets

### 2. Implementation Backend (`Impl_backend`)

Write a `BACKEND` module wrapping the proto_alpha implementation:

- Initialize a proto_alpha sandbox context
- Route `full_op` calls to the actual protocol entry points
- Extract `full_snapshot` from protocol storage (balances, total_supply, pool_tez, frozen map, finalizable, tickets)

### 3. Activate Conformance Testing

Once `Impl_backend` exists, uncomment one line in `test_clst_full_model.ml`:

```ocaml
module Conformance_tests =
  Make_tests (Make_product (Model_backend) (Impl_backend))
```

This instantly turns all 26 property tests into conformance tests that
verify model-implementation agreement at every step, with no additional
test code required.

## Build Instructions

**Prerequisites:** opam switch `rocq` with OCaml 4.14.2 and Rocq 9.1.0.

```bash
# Compile Rocq proofs
cd src/proto_alpha/lib_protocol/test/formal/clst
opam exec --switch rocq -- make

# Run full-model tests (26 tests)
cd src/proto_alpha/lib_protocol/test/formal
opam exec --switch rocq -- dune exec clst/test/test_clst_full_model.exe

# Run Level 1 tests (6 tests)
opam exec --switch rocq -- dune exec clst/test/test_clst_model.exe
```
