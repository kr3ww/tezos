# CLST Audit Methodology: Model-Based Verification

## Overview

The CLST formal specification uses a **model-based verification** approach
combining mechanized theorem proving with property-based testing (PBT).
The methodology can be summarized as:

1. A **formal model** of the contract is written in Rocq (formerly Coq) and
   **certified** via machine-checked proofs.
2. The model is **extracted** to executable OCaml code.
3. PBT validates that the **implementation conforms to the model** by running
   the same inputs through both and comparing outputs.

This two-layer approach means the proofs guarantee properties of the
specification, while the tests guarantee that the implementation matches
the specification. Together, they provide end-to-end assurance.

## Layer 1: Formal Specification and Proofs (Rocq)

### What is specified

The Rocq specification models the CLST contract at two levels:

- **Level 1** (`CLSTContract.v`): The FA2 token contract with 1:1 exchange
  rate. Covers deposit, redeem, and transfer batch operations with error
  handling.

- **Full model** (`CLSTFullContract.v`): The complete whitepaper
  specification with variable exchange rate R = L/S, staking rewards,
  slashing, frozen/finalize/release lifecycle.

- **White-paper spec** (`Celestez.v`): An abstract specification using
  rational arithmetic (Q) that directly encodes the mathematical
  definitions from the Celestez white paper.

### What is proved

All proofs are machine-checked by Rocq 9.1. There are **zero Admitted
proofs** (no unfinished obligations). The proved properties include:

**Conservation** (token accounting integrity):
- `ledger_sum(ledger) = total_supply` is preserved by every operation
  (deposit, redeem, transfer, reward, slash, finalize, release).

**Non-negativity** (no negative balances or state):
- All balances, total_supply, pool_tez, frozen buckets, and finalizable
  remain >= 0 after every operation, given appropriate preconditions.

**Zero-supply floor** (Whitepaper Invariant 1):
- When S = 0 (all tokens burned), L = 0 (pool is empty). Preserved by
  all operations.

**Exchange rate properties**:
- Reward strictly increases R (more tez per token).
- Deposit preserves R exactly (when division is exact).

**Frozen accounting**:
- Redeem correctly transfers tez_value = u * L / S to the frozen bucket.
- Finalize zeroes the bucket and adds to finalizable.

**Refinement** (spec-to-spec):
- Level 1 spec correctly specializes the white-paper spec at R = 1.
- Full spec correctly implements the white-paper spec for all
  transitions (deposit, redeem, reward, slash, finalize, release).

### Trust base

The only axiom in the entire development is
`cycle_length_pos : cycle_length > 0` in `Celestez.v`, which states that
the cycle length is a positive natural number. This is a natural
parameter constraint, not a logical assumption.

## Layer 2: Extraction and PBT (OCaml)

### Extraction

The Rocq specification is extracted to OCaml using Rocq's built-in
extraction mechanism. This produces executable code (`clst_model.ml`,
`clst_full_model.ml`) that implements the exact same state transitions
as the proved specification. Integers are represented as `int64` via
arithmetic shims (`clst_model_shims.ml`).

### Property-Based Testing

QCheck property-based tests exercise the extracted model with thousands
of random operation sequences. The test suite includes **25 tests**:

- **6 Level 1 tests** (`test_clst_model.ml`): Conservation, non-negativity,
  deposit scenarios, transfer supply preservation, redeem error behavior,
  and transfer commutativity.

- **19 full-model tests** (`test_clst_full_model.ml`): Organized in 5 groups:
  - **A. Core invariants** (3 tests): Conservation, non-negativity,
    zero-supply floor.
  - **B. Transition specifics** (5 tests): Reward, slash (pool + frozen
    buckets), finalize/release, transfer preservation.
  - **C. Variable R mechanics** (4 tests): Deposit minting formula,
    redeem tez value, rate preservation, floor rounding.
  - **D. Lifecycle and integration** (4 tests): Roundtrip, full lifecycle,
    slash+frozen interaction, supply drain.
  - **E. Edge cases** (3 tests): Large values, genesis deposit,
    finalize idempotency.

### Dual-Mode Architecture (BACKEND Functor)

The full-model tests are structured as a **functor parameterized by a
BACKEND module type**:

```ocaml
module type BACKEND = sig
  type t
  val empty : t
  val apply : t -> full_op -> t option
  val snapshot : t -> full_snapshot
end
```

This enables two modes:

1. **Model-only** (`Model_backend`): Tests run against the extracted Rocq
   model. This validates the internal consistency of the specification
   (e.g., "does the model actually preserve conservation?").

2. **Conformance** (`Make_product(Model_backend)(Impl_backend)`): A
   **product functor** runs every operation through both the model and
   the implementation in parallel, comparing snapshots after each step.
   Any divergence (different output, one succeeds while the other fails,
   or different resulting state) causes an immediate test failure with
   a diagnostic showing both snapshots and the offending operation.

In conformance mode, every property test implicitly includes a
model-implementation agreement check at every step. A conservation test
doesn't just verify "the model preserves conservation" but also "the
model and implementation agree on the resulting state." This eliminates
the need for separate conformance tests.

## Assurance Chain

```
White paper (mathematical definitions)
    |
    | formalized as
    v
Celestez.v (Q-arithmetic spec, small-step semantics)
    |
    | refined by (CLSTFullRefinement.v proves correspondence)
    v
CLSTFullContract.v (Z-arithmetic spec, per-operation functions)
    |
    | extracted to
    v
clst_full_model.ml (executable OCaml, exact same logic)
    |
    | compared against (Make_product functor)
    v
proto_alpha implementation (actual Tezos protocol code)
```

Each arrow is verified:
- Refinement is proved in Rocq (machine-checked).
- Extraction is Rocq's trusted extraction mechanism.
- Conformance is checked by PBT at runtime (25,000+ test cases per property).

## Limitations

- **Integer rounding**: The Rocq proofs and the Z-arithmetic model use
  `Z.div` (floor division). The refinement to the Q-arithmetic white-paper
  spec holds exactly only when division is exact. The PBT tests verify
  that floor rounding is applied consistently.

- **Extraction trust**: Rocq's extraction mechanism is part of the trusted
  computing base. The arithmetic shims (`clst_model_shims.ml`) map Rocq's
  arbitrary-precision Z to OCaml's `int64`, which is valid for mutez-scale
  values but would overflow for values exceeding 2^63 - 1.

- **Conformance coverage**: The product backend tests the same operation
  sequences against both model and implementation. Coverage depends on the
  quality of the random generators, not on exhaustive enumeration.
