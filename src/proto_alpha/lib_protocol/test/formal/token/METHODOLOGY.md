# METHODOLOGY.md — Token/Tez Transfer Formal Specification

## What is being verified

`token.ml` in `src/proto_alpha/lib_protocol/` is the **single choke point for all tez
movement** in the Tezos protocol.  Every transfer of tez — minting rewards, burning
fees, moving between contracts — goes through `Token.transfer` or `Token.transfer_n`.
The file maintains an explicit `Total_supply` storage counter alongside a per-container
balance ledger.

The central safety property is **tez conservation**: at every point in protocol
execution, `Total_supply` equals the sum of all container balances.  A bug here would
silently create or destroy tez.

This project formally certifies that the Rocq model of `token.ml` satisfies:

1. **Supply delta law**: every `transfer` changes `Total_supply` by exactly
   `mint_amount − burn_amount` (and by 0 for container-to-container moves).
2. **Balance delta law**: every `transfer` changes only the giver's and receiver's
   balances, by the correct amounts.
3. **`transfer_n` aggregate law**: `transfer_n` with multiple givers behaves as if each
   giver's amount were summed and credited once.
4. **Supply invariant preservation**: if `supply = Σ balances` holds before a transfer
   and the involved containers are in the cover, it holds after.

## Why it matters

A flaw in the conservation argument could allow:

- Silent tez inflation (minter paths that increment supply without matching balance credit)
- Silent tez destruction (burner paths that decrement supply more than the burn amount)
- Balance desynchronisation (ledger and supply diverge, causing future operations to
  miscalculate)

These are high-severity protocol correctness properties.  The formal proof gives a
machine-checked guarantee that the abstract model satisfies them unconditionally, for
all possible inputs and states.

## Verification approach

### Layer 1: Abstract Rocq model

`TokenTypes.v` and `TokenSemantics.v` define a parameterised Rocq model:

```
spend / credit / transfer / transfer_n
```

The container type `C` is an abstract `Section` variable, making the theory generic.
The `Z`-valued ledger and explicit `ts_supply` field mirror the OCaml representation
exactly.

### Layer 2: Rocq proofs (`TokenProofs.v`)

The proofs establish, inside `Section TokenProofs` parameterised by `C` and
`C_eq_dec`:

- **Fold lemmas** (supporting infrastructure): linearity of `fold_left` sums, the
  indicator-function lemma (`fold_indicator_eq`), and `fold_left_update_one`.
- **Primitive lemmas**: `spend_supply_delta`, `credit_supply_delta` — characterise
  `spend` and `credit` individually.
- **Top-level theorems**: `transfer_supply_delta`, `transfer_balance_delta`,
  `spend_all_supply_delta`, `transfer_n_supply_delta`, `transfer_supply_invariant`.

All proofs are checked by the Rocq kernel.  `Print Assumptions` in
`TokenConsistency.v` confirms zero admitted axioms beyond the standard Rocq/Stdlib
axioms.

### Layer 3: Extraction (`TokenExtraction.v`)

The abstract model is instantiated at `container_tag` (8 constructors mirroring
`token.ml`'s `container` type) and extracted to OCaml via `Extraction Language OCaml`.
The `ExtrOcamlZInt` mapping gives `Z → int`.

The extracted file `extraction/token_model.ml` is the **executable oracle** for PBT.

### Layer 4a: Property-based testing (`pbt/test_token_model.ml`)

QCheck 0.27 generates random states, givers, receivers, and amounts, calls the
extracted `transfer` / `transfer_n`, and checks that every property proved in Rocq
holds on random concrete inputs.  This catches extraction bugs and verifies that the
model matches the theorems in practice.

### Layer 4b: Proto_alpha conformance PBT (`pbt/proto_check/test_proto_check.ml`)

The real `Token.transfer` from `proto_alpha` is model-checked against the extracted
Rocq oracle (`ct_transfer`).  For each randomly generated (giver, receiver, amount)
triple a live alpha context is constructed, both the protocol and the model are called
with the same logical inputs, and the following invariants are checked:

- **Success/failure agreement**: if the model returns `None`, the protocol must also
  return an error.  Protocol-only errors (level checks on reward minters, gas) are
  accepted vacuously — the model over-approximates.
- **Supply agreement**: when both succeed, the new `Total_supply` equals
  `model_state'.ts_supply`.
- **Block_fees balance agreement**: when both succeed, the `Block_fees` container
  balance equals `model_state'.ts_ledger CT_Block_fees`.

This layer closes the assurance-chain gap: the model is checked not just against an
independent transcription but against the actual running protocol code.

## Trust base

`Print Assumptions` on all four top-level theorems in `TokenConsistency.v` reports:

```
transfer_supply_delta      → Closed under the global context
transfer_balance_delta     → Closed under the global context
transfer_n_supply_delta    → Closed under the global context
transfer_supply_invariant  → Closed under the global context
```

**Zero admitted proofs.  No extra axioms** beyond what `ZArith` and `List` require
(functional extensionality is not used; no classical logic).

## Assurance chain

```
OCaml token.ml ──────────────────────────────────────────────┐
     |                                                        |
     | [manual transcription — weakest link]                  | [direct call at runtime]
     v                                                        v
TokenTypes.v + TokenSemantics.v        (abstract Rocq model)
     |
     | [Rocq kernel proof-checking]
     v
TokenProofs.v                          (machine-verified theorems)
     |
     | [Rocq extraction, ExtrOcamlZInt]
     v
extraction/token_model.ml             (executable OCaml oracle)
     |              |
     |              | [QCheck, 1 test × 500 cases]
     |              | TOKEN_PROTO_CHECK=true
     |              v
     |      pbt/proto_check/test_proto_check.ml
     |              ^
     |              | [live alpha context, Token.transfer]
     |      proto_alpha Token.transfer
     |
     | [QCheck, 4 properties × 2000 cases]
     v
pbt/test_token_model.ml               (property conformance)
```

**Weakest link**: The transcription from `token.ml` to `TokenSemantics.v` is manual.
If `token.ml` is later changed and the Rocq model is not updated, the proofs remain
valid but no longer certify the actual protocol code.  `test_proto_check.ml` provides
a live runtime cross-check against the actual protocol — a divergence would surface
immediately.

## Limitations

2.**`Z → int` in extraction**: `ExtrOcamlZInt` maps `Z` to OCaml `int`, which wraps
   on 63-bit machines.  The Rocq proofs hold for unbounded integers; overflow is not
   modelled.
3. **`container_tag` abstraction**: the PBT uses 8 abstract tags, not the full set of
   concrete protocol containers (which include contract addresses and baker keys).  The
   tag-based model is sound for the conservation laws but cannot test address-specific
   edge cases.
4. **No gas accounting**: the Rocq model omits gas; `token.ml` wraps every call in
   gas-consuming operations.  Gas failure paths are not covered.
5. **`supply_invariant` scope**: the invariant requires a finite `containers` cover.
   The proof shows that the cover is maintained if the giver and receiver are in the
   cover, but does not automatically extend the cover when a new container appears.
6. **`transfer_n` with empty list**: the OCaml returns `Ok ()` for an empty list; the
   model returns `Some s` (unchanged state).  The conservation law holds trivially in
   this case.
