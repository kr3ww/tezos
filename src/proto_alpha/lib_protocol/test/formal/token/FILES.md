# Token Formal Specification — File Map

## Dependency graph

```
TokenTypes.v
    ├── TokenProofs.v
    │       └── TokenConsistency.v ◄──┐
    ├── TokenSemantics.v               │  (imports all three)
    │       └── TokenConsistency.v ◄──┘
    └── TokenExtraction.v
                └── extraction/TokenTypes.ml  (.mli)
                            └── test/test_token_spec.ml  (QCheck PBT, 13 tests)

test/integration/test_token_model_conformance.ml    (6 ground-term conformance tests)
test/integration/test_token_model_conformance_pbt.ml (4 random-input conformance PBT)
            ^
            │ called against
    proto_alpha Token.transfer  (live alpha context)
    [scenarios derived from TokenConsistency.v examples + random inputs]
```

---

## `theories/TokenTypes.v`

**Purpose**: Abstract model of the three-account architecture from `token.mli`.
All other theory files import this module.

### Inductive types

| Name | Constructors | Mirrors OCaml |
|------|-------------|---------------|
| `giver_kind` | `GiverSource`, `GiverContainer (c : address)` | `[infinite_source \| container]` |
| `receiver_kind` | `ReceiverSink`, `ReceiverContainer (c : address)` | `[infinite_sink \| container]` |
| `token_error` | `InsufficientBalance (a bal amount : Z)`, `NegativeAmount` | error variants in `token.ml` |

### Type aliases and definitions

| Name | Type | Description |
|------|------|-------------|
| `address` | `Z` | Integer account address |
| `ledger` | `list (address * Z)` | Association list of balances |
| `tres A` | `sum token_error A` | Result monad (`inl` = error, `inr` = success) |

### Record

| Name | Fields | Description |
|------|--------|-------------|
| `token_state` | `balances : ledger`, `total_supply : Z` | Protocol state snapshot |

### Ledger functions

| Name | Signature | Description |
|------|-----------|-------------|
| `ledger_get` | `ledger → address → Z` | Look up balance; returns 0 for absent keys |
| `ledger_set` | `ledger → address → Z → ledger` | Prepend `(a, v)` and filter out prior entries for `a` |
| `ledger_sum` | `ledger → Z` | `fold_right` sum of all values |

### Notation and monad helpers

| Name | Type | Description |
|------|------|-------------|
| `tok_ok` | `A → tres A` | Lift value (= `inr`) |
| `tok_err` | `token_error → tres A` | Lift error (= `inl`) |
| `tok_bind` / `>>=` | `tres A → (A → tres B) → tres B` | Monadic bind |

### Operations

| Name | Signature | Semantics |
|------|-----------|-----------|
| `empty_state` | `token_state` | `{ balances=[], total_supply=0 }` |
| `do_mint` | `token_state → address → Z → tres token_state` | Source → container; credits balance, increases supply |
| `do_burn` | `token_state → address → Z → tres token_state` | Container → sink; debits balance, decreases supply; fails if balance < amount |
| `do_move` | `token_state → address → address → Z → tres token_state` | Container → container; moves tokens, preserves supply; fails if src balance < amount |
| `transfer` | `token_state → giver_kind → receiver_kind → Z → tres token_state` | Unified dispatch over all four `giver × receiver` combinations |
| `do_spend` | `token_state → address → Z → tres token_state` | Debit `amount` from container `c`; updates balances only (`total_supply` unchanged) |
| `do_credit` | `token_state → address → Z → tres token_state` | Credit `amount` to container `c`; updates balances only (`total_supply` unchanged) |
| `spend_fold` | `token_state → list (address * Z) → tres (token_state * Z)` | Fold `do_spend` over a giver list; returns final state and total debited |
| `do_transfer_n` | `token_state → list (address * Z) → address → tres token_state` | Multi-giver transfer: filter zeros, fold `do_spend`, then `do_credit` total to receiver |

### Invariants

| Name | Type | Description |
|------|------|-------------|
| `well_formed` | `token_state → Prop` | `∀ (a,v) ∈ balances, 0 ≤ v` ∧ `NoDup (map fst balances)` ∧ `0 ≤ total_supply` |
| `conservation` | `token_state → Prop` | `ledger_sum balances = total_supply` |

### Supporting lemmas (11)

| Name | Statement |
|------|-----------|
| `ledger_get_set_same` | `ledger_get (ledger_set l a v) a = v` |
| `ledger_get_set_other` | `a ≠ b → ledger_get (ledger_set l a v) b = ledger_get l b` |
| `ledger_get_notin_zero` | `¬ In a (map fst l) → ledger_get l a = 0` (helper) |
| `ledger_sum_filter_remove` | `NoDup → ledger_sum (filter (¬a) l) = ledger_sum l − ledger_get l a` |
| `ledger_sum_set_update` | `ledger_get l a = v_old → NoDup → ledger_sum (ledger_set l a v_new) = ledger_sum l − v_old + v_new` |
| `NoDup_map_fst_filter` | `filter` preserves `NoDup` on the key list |
| `NoDup_ledger_set` | `ledger_set` preserves `NoDup` |
| `ledger_set_twice` | `ledger_set (ledger_set l a v1) a v2 = ledger_set l a v2` |
| `nonneg_ledger_set` | Non-negativity of entries is preserved by `ledger_set` |
| `ledger_sum_nonneg` | Non-negative ledger has non-negative sum |
| `ledger_get_le_sum` | `NoDup → nonneg → ledger_get l a ≤ ledger_sum l` |
| `ledger_get_nonneg` | Per-entry non-negativity implies `ledger_get l c ≥ 0` |

---

## `theories/TokenProofs.v`

**Purpose**: Machine-verified proofs that conservation and well-formedness are
preserved by all operations.  Imports `TokenTypes`.

### Helper lemma

| Name | Statement | Proof strategy |
|------|-----------|----------------|
| `ledger_sum_double_set` | `src ≠ dst → NoDup → amount ≤ src_bal → ledger_sum(set(set l src (src−amt)) dst (dst+amt)) = ledger_sum l` | Two calls to `ledger_sum_set_update` + `ledger_get_set_other` |

### Conservation theorems

| Name | Statement | Key steps |
|------|-----------|-----------|
| `mint_preserves_conservation` | `conservation st → well_formed st → do_mint = inr st' → conservation st'` | `ledger_sum_set_update` + `lia` |
| `burn_preserves_conservation` | same pattern for burn | same |
| `move_preserves_conservation` | same pattern; two branches: `src = dst` (uses `ledger_set_twice`) and `src ≠ dst` (uses `ledger_sum_double_set`) | `change` + `Z.sub_add` + `ledger_set_twice` for src=dst branch |
| `transfer_preserves_conservation` | dispatch over `giver × receiver`; delegates to the three base cases | `destruct g, r` |

### Well-formedness theorems

| Name | Statement | Key steps |
|------|-----------|-----------|
| `mint_preserves_well_formed` | `well_formed st → 0 ≤ amount → do_mint = inr st' → well_formed st'` | `nonneg_ledger_set`, `NoDup_ledger_set`, `lia` |
| `burn_preserves_well_formed` | additionally requires `conservation st` to bound new supply | `ledger_get_le_sum` to show supply remains non-negative |
| `move_preserves_well_formed` | `well_formed st → 0 ≤ amount → do_move = inr st' → well_formed st'` | Two `nonneg_ledger_set` calls (src, then dst) |
| `transfer_preserves_well_formed` | dispatch over `giver × receiver` | `destruct g, r` |

### Combined invariant theorems

| Name | Statement |
|------|-----------|
| `invariant_empty` | `invariant empty_state` — the empty state satisfies both invariants; no external initialization needed |
| `invariant_preserved` | `0 ≤ amount → invariant st → transfer = inr st' → invariant st'` — single theorem covering all four combos |

### `do_transfer_n` helper infrastructure

| Name | Statement | Role |
|------|-----------|------|
| `spend_sum_decreases` | `well_formed st → do_spend = inr st' → sum decreases by amount ∧ ts unchanged` | Quantifies ledger effect of a single spend |
| `spend_preserves_well_formed` | `well_formed st → 0 ≤ amount ≤ bal → do_spend = inr st' → well_formed st'` | Structural invariant for a single spend |
| `credit_sum_increases` | `well_formed st → do_credit = inr st' → sum increases by amount ∧ ts unchanged` | Quantifies ledger effect of a single credit |
| `credit_preserves_well_formed` | `well_formed st → 0 ≤ amount → do_credit = inr st' → well_formed st'` | Structural invariant for a single credit |
| `spend_fold_inv` | `well_formed st → spend_fold = inr (st', total) → sum − total ∧ ts unchanged ∧ 0 ≤ total ∧ well_formed st'` | Inductive invariant for the fold; base of `transfer_n` proofs |

### `do_transfer_n` theorems

| Name | Statement |
|------|-----------|
| `transfer_n_preserves_conservation` | `conservation st → well_formed st → do_transfer_n = inr st' → conservation st'` |
| `transfer_n_preserves_well_formed` | `well_formed st → do_transfer_n = inr st' → well_formed st'` |

### Overflow guard

`no_overflow` is defined as `st.total_supply ≤ 2^62` — the bound where `Z`-integer
arithmetic in the Rocq model remains faithful to OCaml `int` on 64-bit platforms.

| Name | Statement |
|------|-----------|
| `mint_preserves_no_overflow` | `no_overflow st → ts + amount ≤ 2^62 → do_mint = inr st' → no_overflow st'` |
| `burn_preserves_no_overflow` | `no_overflow st → do_burn = inr st' → no_overflow st'` |
| `move_preserves_no_overflow` | `no_overflow st → do_move = inr st' → no_overflow st'` |
| `transfer_preserves_no_overflow` | Unified dispatch; source-case requires `ts + amount ≤ 2^62` |

### Key design decisions

- `do_move` uses internal `let src_bal := ...; let l1 := ...; let dst1 := ...` bindings.
  After `injection Hmove as Hmove; subst`, these become opaque in the goal.  `simpl` /
  `cbn` partially reduce them but leave terms that `rewrite` cannot match.  The fix is
  `change` with the fully-expanded concrete term before each `rewrite` in both the
  conservation and well-formedness proofs.
- The `src = dst` branch of `move_preserves_conservation` requires `ledger_set_twice`
  (not in the Rocq stdlib) to collapse the double set before applying
  `ledger_sum_set_update`.
- `spend_fold_inv` base case: `repeat split` recurses into the transparent `well_formed`
  Definition, producing 6 goals instead of 4.  Fix: use `refine (conj _ (conj _ (conj _ _)))`
  to produce exactly 4 goals matching the invariant tuple.
- `spend_fold_inv` and `transfer_n` proofs use `cbv zeta` + `remember ... eqn:Hsf. symmetry in Hsf.`
  + `cbn iota` + `cbn [tok_bind]` to reduce the monadic chain without unfolding the
  `spend_fold` Fixpoint prematurely (which `simpl` would do).

---

## `theories/TokenSemantics.v`

**Purpose**: Semantic properties — what each operation does to balances and supply.
Imports `TokenTypes`.

### Supply theorems

| Name | Statement |
|------|-----------|
| `mint_increases_supply` | `do_mint = inr st' → st'.total_supply = st.total_supply + amount` |
| `burn_decreases_supply` | `do_burn = inr st' → st'.total_supply = st.total_supply − amount` |
| `move_preserves_supply` | `do_move = inr st' → st'.total_supply = st.total_supply` |
| `transfer_mint_increases_supply` | Mint-flavor transfer increases supply by amount |
| `transfer_burn_decreases_supply` | Burn-flavor transfer decreases supply by amount |
| `transfer_move_preserves_supply` | Move-flavor transfer preserves supply |

### Balance theorems

| Name | Statement |
|------|-----------|
| `mint_credits_receiver` | `do_mint = inr st' → ledger_get st'.balances c = ledger_get st.balances c + amount` |
| `mint_preserves_other_balances` | `c ≠ other → do_mint = inr st' → other balance unchanged` |
| `burn_debits_sender` | `do_burn = inr st' → ledger_get st'.balances c = ledger_get st.balances c − amount` |
| `burn_preserves_other_balances` | `c ≠ other → do_burn = inr st' → other balance unchanged` |
| `move_debits_sender` | `src ≠ dst → do_move = inr st' → src balance decreases by amount` |
| `move_credits_receiver` | `src ≠ dst → do_move = inr st' → dst balance increases by amount` |

### Failure theorems

| Name | Statement |
|------|-----------|
| `burn_fails_insufficient` | `ledger_get st.balances c < amount → 0 ≤ amount → ∃ e, do_burn = inl e` |
| `move_fails_insufficient` | `ledger_get st.balances src < amount → 0 ≤ amount → ∃ e, do_move = inl e` |

### Key design decisions

`move_debits_sender` and `move_credits_receiver` use the `change` tactic to
materialize the fully-expanded `ledger_get (ledger_set (ledger_set ...) ...) ...`
term before applying `ledger_get_set_same` / `ledger_get_set_other`.  See
`TokenProofs.v` design notes for the root cause.

---

## `theories/TokenConsistency.v`

**Purpose**: Concrete witnesses and `Print Assumptions` audit.
Imports `TokenTypes`, `TokenProofs`, `TokenSemantics`.

### Inhabited witness

| Name | Statement |
|------|-----------|
| `empty_state_conservation` | `conservation empty_state` |
| `empty_state_well_formed` | `well_formed empty_state` |
| `spec_is_inhabited` | `∃ st, conservation st ∧ well_formed st` |

### Ground-term examples

All proved by `reflexivity` (kernel-level computation):

| Name | Statement |
|------|-----------|
| `ex_mint_10` | `do_mint empty_state 0 10 = inr {balances=[(0,10)]; total_supply=10}` |
| `ex_burn_5` | `do_burn {(0,10); ts=10} 0 5 = inr {(0,5); ts=5}` |
| `ex_move_3` | `do_move {(0,10); ts=10} 0 1 3 = inr {(1,3);(0,7); ts=10}` |
| `ex_burn_fails` | `do_burn {(0,3); ts=3} 0 5 = inl (InsufficientBalance 0 3 5)` |
| `ex_move_fails` | `do_move {(0,2); ts=2} 0 1 5 = inl (InsufficientBalance 0 2 5)` |
| `ex_sequence` | Mint(100)→move(40)→burn(40): `ts=60`, `bal[0]=60` |

### Print Assumptions results

```
transfer_preserves_conservation  → Closed under the global context
transfer_preserves_well_formed   → Closed under the global context
spec_is_inhabited                → Closed under the global context
transfer_mint_increases_supply   → Closed under the global context
transfer_burn_decreases_supply   → Closed under the global context
transfer_move_preserves_supply   → Closed under the global context
invariant_preserved              → Closed under the global context
transfer_n_preserves_conservation → Closed under the global context
transfer_preserves_no_overflow   → Closed under the global context
```

Zero admitted axioms.  No functional extensionality.  No classical logic.

---

## `theories/TokenExtraction.v`

**Purpose**: Extraction directives.  Imports `TokenTypes` only.
Writes `extraction/TokenTypes.ml` and `extraction/TokenTypes.mli`.

### Extraction mappings

| Rocq type / constant | OCaml target | Reason |
|---------------------|--------------|--------|
| `Z` (inductive) | `int` | Avoid `ExtrOcamlZInt` (generates broken `open BinInt`) |
| `positive` (inductive) | `int` | Required companion to `Z` |
| `N` (inductive) | `int` | Required companion |
| `Z.add`, `Z.sub`, `Z.mul`, `Z.opp` | `(+)`, `(-)`, `( * )`, `(~-)` | Inline arithmetic |
| `Z.eqb`, `Z.ltb`, `Z.leb`, `Z.gtb`, `Z.geb` | `(=)`, `(<)`, `(<=)`, `(>)`, `(>=)` | Comparison operators |
| `Z.compare` | inline comparator returning `Eq/Lt/Gt` | |
| `nat` (inductive) | `int` | Needed for `List.length` etc. |
| `List.fold_right` | `(fun f a l -> List.fold_right f l a)` | Argument-order swap (Rocq: f, init, list; OCaml: f, list, init) |
| `sum` (inductive) | `tres_result` with `Err` / `Val` | Avoids `result` constructor order mismatch |
| `negb`, `andb`, `orb` | `(not)`, `(&&)`, `(\|\|)` | Inline boolean ops |

`ExtrOcamlBasic` handles `bool`, `list`, `option`, `prod`, `unit` — these are not
overridden.

---

## `extraction/token_model_shims.ml`

**Purpose**: Hand-written OCaml shim defining the custom result type used by extracted code.

```ocaml
type ('a, 'b) tres_result = Err of 'a | Val of 'b
```

**Why not `result`**: OCaml's `result` has `Ok : 'a` for the *success* type, but Rocq's
`sum A B` has `inl : A` for the *left* (error) type.  Mapping `sum` to `result` would
make `Ok` carry the error value, silently inverting success/failure semantics.

---

## `extraction/TokenTypes.ml` and `extraction/TokenTypes.mli`

**Generated by**: `Extraction Library TokenTypes` in `TokenExtraction.v`.
Do not edit — regenerate with `opam exec --switch rocq -- make` in `token/`.

---

## `extraction/dune`

Two-library setup required to avoid circular `-open` dependency:

```dune
(library
 (name token_model_shims)
 (wrapped false)
 (modules token_model_shims))

(library
 (name token_model)
 (wrapped false)
 (modules TokenTypes)
 (libraries token_model_shims)
 (flags (:standard -w -26-33-39 -open Token_model_shims)))
```

`token_model_shims` must be a separate library because `TokenTypes.mli` references
`tres_result`, which is defined in the shim.  If both modules were in one library,
the `-open Token_model_shims` flag would apply before the shim's own interface is
resolved, creating a circular dependency.

---

## `test/test_token_spec.ml`

**Purpose**: QCheck property-based tests against the extracted oracle (13 tests).

### Generators

| Generator | Type | Description |
|-----------|------|-------------|
| `gen_state` | `token_state Gen.t` | Mints to 1–5 random accounts in [0..9] with amounts in [1..100] |
| `arb_state` | `token_state arbitrary` | Wrapper with printer |
| `arb_address` | `int arbitrary` | Random address in [0..9] |
| `arb_amount` | `int arbitrary` | Random amount in [0..200] |

### Properties

| Test | Property | Cases |
|------|----------|-------|
| `mint_preserves_invariants` | `inv` (conservation ∧ non-negativity) holds after successful mint | 1000 |
| `burn_preserves_invariants` | `inv` holds after successful burn | 1000 |
| `move_preserves_invariants` | `inv` holds after successful move | 1000 |
| `move_preserves_total_supply` | `total_supply` unchanged by move | 1000 |
| `mint_increases_supply_by_amount` | `st'.total_supply = st.total_supply + amount` on success | 1000 |
| `burn_decreases_supply_by_amount` | `st'.total_supply = st.total_supply − amount` on success | 1000 |
| `burn_fails_iff_insufficient_balance` | `Err(InsufficientBalance) ↔ balance < amount` | 1000 |
| `transfer_preserves_invariants` | all four `giver × receiver` combos preserve `inv` | 2000 |
| `example_mint_10` – `example_move_fails` | ground-term regression (5 tests) | 1 each |

---

## `test/dune`

```dune
(executable
 (name test_token_spec)
 (modules test_token_spec)
 (libraries token_model token_model_shims qcheck-core qcheck-core.runner))
```

---

## `test/integration/test_token_model_conformance.ml`

**Purpose**: Integration conformance tests — cross-checks the 6 Rocq ground-term
examples against the production `Token.transfer` API (6 tests).

### Test structure

A fresh `Alpha_context.t` is created per test via `Block.alpha_context`.  Initial
balances are established by minting from `` `Minted `` via `Token.transfer`.  The test
operation is then applied and balances read via `Token.Internal_for_tests.balance` /
`Contract.get_total_supply`.  Amounts are in mutez (matching the Rocq model integers).

### Tests

| Test | Rocq origin | Production check |
|------|-------------|-----------------|
| TC1 | `ex_mint_10` | balance = 10, total_supply += 10 |
| TC2 | `ex_burn_5` | balance = 5, total_supply -= 5 |
| TC3 | `ex_move_3` | src = 7, dst = 3, total_supply unchanged |
| TC4 | `ex_burn_fails` | `Balance_too_low` error |
| TC5 | `ex_move_fails` | `Balance_too_low` error |
| TC6 | `ex_sequence` | A = 60, total_supply = initial + 60 |

Failure tests (TC4, TC5) use `let*!@ res = Token.transfer ...` to extract the
synchronous `result` from the Lwt+context pair, then pass to
`Assert.proto_error_with_info ~loc "Balance too low"`.

---

## `test/integration/test_token_model_conformance_pbt.ml`

**Purpose**: Conformance PBT against the production `Token.transfer` using seeded
`Random.State` loops (100 iterations each).  Does **not** link the extracted model;
tests the production code path directly against Rocq-proved arithmetic properties.

### Tests

| Test | Property | Seed | Iterations |
|------|----------|------|------------|
| `pbt_mint` | `ts += amount`, `balance = amount` for random amounts [1,1000] | 42 | 100 |
| `pbt_burn` | 50 success (amount < init): `ts −= amount`, `balance −= amount`; 50 failure (amount > init): `Balance_too_low` | 43 | 100 |
| `pbt_move` | 50 success: supply unchanged, balances shift; 50 failure: `Balance_too_low` | 44 | 100 |
| `pbt_sequence` | Random mint→move→burn: `ts_final = ts_initial + mint_total − burn_total` | 45 | 30 |

Seeded `Random.State` (not `Random.int`) is used so tests are deterministic and
reproducible without QCheck's runner infrastructure.  Total supply is tracked relative
to `ts_initial` (the bootstrap context contributes ~4_000_000 tez to the global supply).

---

## `Makefile` / `_CoqProject`

Standard Rocq project Makefile generated from `_CoqProject`:

```
-Q theories TokenSpec
theories/TokenTypes.v
theories/TokenProofs.v
theories/TokenSemantics.v
theories/TokenConsistency.v
theories/TokenExtraction.v
```

The `-Q theories TokenSpec` flag registers the `theories/` directory under the logical
name `TokenSpec`, so files import each other as `From TokenSpec Require Import TokenTypes`.

---

## `.gitignore`

Excludes Rocq compiled artifacts (`.vo`, `.vok`, `.vos`, `.glob`, `.aux`,
`.lia.cache`, `.Makefile.coq.d`, `Makefile.coq`, `Makefile.coq.conf`) and the
root-level stale extraction artefacts (`TokenTypes.ml`, `TokenTypes.mli`).  The
canonical extracted files live in `extraction/`.
