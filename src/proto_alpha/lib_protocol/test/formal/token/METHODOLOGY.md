# METHODOLOGY.md — Token Formal Specification

## What is being verified

`token.ml` in `src/proto_alpha/lib_protocol/` is the **single choke point for all tez
movement** in the Tezos protocol.  Every transfer of tez — minting rewards, burning
fees, moving between contracts — goes through `Token.transfer`.  The module maintains
an explicit `Total_supply` counter alongside a per-container balance ledger.

The central safety property is **tez conservation**: at every point in protocol
execution, `ledger_sum(balances) = total_supply`.  A bug here would silently create or
destroy tez.

This project formally certifies that the Rocq model satisfies:

1. **Conservation invariant**: `ledger_sum(balances) = total_supply` is preserved by
   every operation (mint, burn, move, transfer, transfer_n).
2. **Well-formedness invariant**: all balances remain non-negative, keys remain distinct
   (`NoDup`), and `total_supply` remains non-negative.
3. **Semantic laws**: each operation changes exactly the right balances by exactly the
   right amounts (mint credits receiver and increases supply; burn debits sender and
   decreases supply; move debits sender, credits receiver, preserves supply).
4. **Failure guards**: operations fail exactly when preconditions are violated
   (insufficient balance, negative amount).
5. **Combined invariant**: `invariant = conservation ∧ well_formed` is preserved by
   all transfers, with `invariant_empty` proving the chain is self-contained.
6. **Overflow bound**: `no_overflow` (supply ≤ 2^62) is preserved by all operations,
   characterising the regime where Z-integer proofs faithfully model OCaml `int`.

## Why it matters

A flaw in the conservation argument could allow:

- Silent tez inflation (mint paths that increment supply without matching balance credit)
- Silent tez destruction (burn paths that decrement supply more than the burn amount)
- Balance desynchronisation (ledger and supply diverge, causing future operations to
  miscalculate or the invariant proof to become vacuous)
- Negative balances (incorrect guard logic allowing overdraft)

These are high-severity protocol correctness properties.  The formal proof gives a
machine-checked guarantee that the abstract model satisfies them unconditionally, for
all possible inputs and states.

## Verification approach

### Layer 1: Abstract Rocq model (`TokenTypes.v`)

Defines the three-account architecture from `token.mli`:

```
infinite_source → container   (mint:  total_supply ++)
container       → infinite_sink  (burn:  total_supply --)
container       → container   (move:  total_supply preserved)
transfer: unified dispatch over giver_kind × receiver_kind
```

The ledger is `list (address * Z)` with a total `ledger_get` (returns 0 for absent
keys) and a canonical `ledger_set` (prepend + filter).  The `Z`-valued amounts and
`total_supply` mirror the int64 representation in the protocol.  The `tres` result monad
(`sum token_error A`) mirrors OCaml's `Result.t`.

### Layer 2: Rocq proofs (`TokenProofs.v`, `TokenSemantics.v`)

`TokenProofs.v` establishes that conservation and well-formedness are preserved:

- **Ledger infrastructure**: `ledger_sum_set_update`, `ledger_set_twice`,
  `NoDup_ledger_set`, `nonneg_ledger_set`, `ledger_get_le_sum` — the algebraic
  foundation for all proofs.
- **Per-operation preservation theorems**: `mint_preserves_conservation`,
  `burn_preserves_conservation`, `move_preserves_conservation` (two branches: src = dst
  and src ≠ dst), and the unified `transfer_preserves_conservation`.
- **Helper lemma**: `ledger_sum_double_set` — characterises the two-step `ledger_set`
  in `do_move` for the `src ≠ dst` case.

`TokenSemantics.v` establishes what each operation does:

- Supply delta laws (mint +amount, burn −amount, move 0)
- Balance delta laws (receiver credited, sender debited, others unchanged)
- Failure guard theorems (operation fails iff balance < amount)

All proofs are checked by the Rocq kernel.

### Layer 3: Extraction (`TokenExtraction.v`)

The model is extracted to OCaml via `Extraction Library TokenTypes`.  Key mappings:

- `Z → int` via explicit `Extract Inductive Z` + `Extract Inlined Constant Z.xxx`
  directives (not `ExtrOcamlZInt`, which generates references to non-existent modules)
- `sum → tres_result` via a custom shim (`Err`/`Val`) to avoid the `result` type
  parameter order mismatch
- `List.fold_right` argument-order swap via an inline lambda

The extracted file `extraction/TokenTypes.ml` is the **executable oracle** for PBT.

### Layer 4a: Property-based testing (`test/test_token_spec.ml`)

QCheck 0.27 generates random states (built by minting to 1–5 random accounts),
addresses, and amounts, then calls the extracted `do_mint` / `do_burn` / `do_move` /
`transfer` and checks that every invariant proved in Rocq holds on random concrete
inputs (13 tests, 1000–2000 cases each).  This catches extraction bugs and verifies
that the model matches the theorems in practice.

### Layer 4b: Integration conformance tests (`test/integration/test_token_model_conformance.ml`)

The six ground-term examples proved by `reflexivity` in `TokenConsistency.v` are
re-encoded as integration tests against the real `Token.transfer` from `proto_alpha`
using a live alpha context.  For each scenario:

- A fresh context is bootstrapped via `Block.alpha_context`.
- Initial balances are established by minting from `` `Minted ``.
- The operation is applied via `Token.transfer`.
- Balances and total supply are read back via `Token.Internal_for_tests.balance` and
  `Contract.get_total_supply` and compared against the Rocq-predicted values.

This layer closes the assurance-chain gap: the model's ground-term predictions are
checked not against the extracted OCaml but against the **actual running protocol code**.

### Layer 4c: Conformance PBT (`test/integration/test_token_model_conformance_pbt.ml`)

Four PBT tests exercise random-input paths against production `Token.transfer`
using seeded `Random.State` loops (100 iterations each).  Each test checks a
Rocq-proved arithmetic property (supply delta, balance delta, failure condition)
against the actual protocol output:

- `pbt_mint`: random amounts in [1, 1000]; verifies `ts += amount` and `balance = amount`.
- `pbt_burn`: 50 success + 50 overflow-failure cases; verifies supply/balance arithmetic
  and that `Balance_too_low` is raised exactly when amount > balance.
- `pbt_move`: 50 success + 50 failure cases; verifies supply preservation and error semantics.
- `pbt_sequence`: random mint→move→burn chains; verifies `ts_delta = mint_total − burn_total`.

This layer does not link the extracted model; it tests the production code path directly.
Seeded `Random.State` ensures reproducibility across runs.

## Trust base

`Print Assumptions` in `TokenConsistency.v` on all top-level theorems reports:

```
transfer_preserves_conservation   → Closed under the global context
transfer_preserves_well_formed    → Closed under the global context
spec_is_inhabited                 → Closed under the global context
transfer_mint_increases_supply    → Closed under the global context
transfer_burn_decreases_supply    → Closed under the global context
transfer_move_preserves_supply    → Closed under the global context
invariant_preserved               → Closed under the global context
transfer_n_preserves_conservation → Closed under the global context
transfer_preserves_no_overflow    → Closed under the global context
```

**Zero admitted proofs.  No extra axioms** beyond what `ZArith` and `List` require.
No functional extensionality.  No classical logic.

## Assurance chain

```
OCaml token.ml ──────────────────────────────────────────────────┐
     |                                                            |
     | [manual transcription — weakest link]                      | [direct call via Token.transfer]
     v                                                            v
TokenTypes.v + TokenSemantics.v        (abstract Rocq model)
     |
     | [Rocq kernel proof-checking]
     v
TokenProofs.v + TokenSemantics.v       (machine-verified theorems)
     |
     | [Rocq extraction, explicit Z→int + tres_result shim]
     v
extraction/TokenTypes.ml               (executable OCaml oracle)
     |
     | [QCheck, 13 properties × 1000–2000 cases]
     v
test/test_token_spec.ml                (property conformance PBT)

test/integration/test_token_model_conformance.ml
     ^
     | [6 ground-term scenarios × live alpha context]
proto_alpha Token.transfer             (production implementation)
     ^
     | [4 random-input PBT × 100 iterations each, no extracted model]
test/integration/test_token_model_conformance_pbt.ml
```

**Weakest link**: The transcription from `token.ml` to `TokenTypes.v` /
`TokenSemantics.v` is manual.  If `token.ml` is later changed and the Rocq model is
not updated, the proofs remain valid but no longer certify the actual protocol code.
The integration conformance tests provide a live cross-check against the actual protocol
for the 6 ground-term scenarios — a divergence would surface immediately.

## Limitations

1. **Conformance tests cover ground-term examples only** (TC1–TC6): the 6 integration
   tests verify concrete scenarios from `TokenConsistency.v` against `token.ml`.
   The conformance PBT (`test_token_model_conformance_pbt.ml`) extends this with random
   inputs, but still uses small amounts — it does not exhaustively cover all paths.
   The extracted-model PBT suite (`test_token_spec.ml`) provides broader structural coverage.
2. **`Z → int` in extraction**: the Rocq proofs hold for unbounded integers.  The
   `no_overflow` family of theorems documents the regime where the extraction is faithful
   (supply ≤ 2^62).  The PBT suites use small amounts and do not exercise overflow.
3. **Abstracted address space**: `address = Z` drops Tezos-specific address encoding.
   Conservation and well-formedness theorems are unaffected, but the model cannot
   reason about address-type-specific restrictions.
4. **No gas accounting**: the Rocq model omits gas; `token.ml` wraps every call in
   gas-consuming context operations.  Gas failure paths are not covered.
5. **`do_move` let-binding opacity**: proofs for `move_debits_sender` and
   `move_credits_receiver` in `TokenSemantics.v` require the `change` tactic to bypass
   Rocq's failure to reduce opaque internal `let`-bindings for `rewrite`.  This is a
   proof-engineering workaround, not a soundness issue.
6. **`transfer_n` conformance gap**: conservation and well-formedness are proved for
   `do_transfer_n` in Rocq, but the integration conformance tests cover only single-giver
   scenarios.  Multi-giver conformance would require constructing multi-entry giver lists
   through the production API.
