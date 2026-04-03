# STATUS.md — Token Formal Specification

## Summary

The Token formal specification provides machine-checked proofs of tez conservation
and well-formedness properties for the three-account model of `token.ml`, plus a
two-tier test infrastructure that validates the extracted model.  All Rocq proofs are
complete with **zero admitted proofs** and **no extra axioms**.  All QCheck PBT tests
pass.  Six integration conformance tests cross-check the production `Token.transfer`
against the Rocq ground-term examples.

---

## Completed

### Rocq Formal Proofs

All `.v` files compile under Rocq 9.x.  `Print Assumptions` on every top-level theorem
in `TokenConsistency.v` reports "Closed under the global context" — no admitted proofs,
no functional extensionality, no classical axioms.

**Supporting infrastructure** (11 lemmas in `TokenTypes.v`):

| Lemma | Statement |
|-------|-----------|
| `ledger_get_set_same` | `ledger_get (ledger_set l a v) a = v` |
| `ledger_get_set_other` | `a ≠ b → ledger_get (ledger_set l a v) b = ledger_get l b` |
| `ledger_sum_filter_remove` | `NoDup → ledger_sum (filter (¬a) l) = ledger_sum l − ledger_get l a` |
| `ledger_sum_set_update` | `ledger_get l a = v_old → NoDup → ledger_sum (ledger_set l a v_new) = ledger_sum l − v_old + v_new` |
| `NoDup_map_fst_filter` | `filter` preserves `NoDup` on the key list |
| `NoDup_ledger_set` | `ledger_set` preserves `NoDup` on the key list |
| `ledger_set_twice` | `ledger_set (ledger_set l a v1) a v2 = ledger_set l a v2` |
| `nonneg_ledger_set` | Non-negativity of entries is preserved by `ledger_set` |
| `ledger_sum_nonneg` | Non-negative ledger has non-negative sum |
| `ledger_get_le_sum` | `NoDup → nonneg → ledger_get l a ≤ ledger_sum l` |
| `ledger_get_nonneg` | Per-entry non-negativity implies `ledger_get l c ≥ 0` |

**Helper lemma** (`TokenProofs.v`, 1 lemma):

| Lemma | Statement |
|-------|-----------|
| `ledger_sum_double_set` | `src ≠ dst → NoDup → amount ≤ src_bal → ledger_sum (set(set l src (src−amt)) dst (dst+amt)) = ledger_sum l` |

**Top-level theorems** (14 across `TokenProofs.v` and `TokenSemantics.v`):

| Theorem | Statement |
|---------|-----------|
| `mint_preserves_conservation` | `conservation st → well_formed st → do_mint = inr st' → conservation st'` |
| `mint_preserves_well_formed` | `well_formed st → 0 ≤ amount → do_mint = inr st' → well_formed st'` |
| `burn_preserves_conservation` | `conservation st → well_formed st → do_burn = inr st' → conservation st'` |
| `burn_preserves_well_formed` | `conservation st → well_formed st → 0 ≤ amount → do_burn = inr st' → well_formed st'` |
| `move_preserves_conservation` | `conservation st → well_formed st → do_move = inr st' → conservation st'` |
| `move_preserves_well_formed` | `well_formed st → 0 ≤ amount → do_move = inr st' → well_formed st'` |
| `transfer_preserves_conservation` | All four `giver × receiver` combos preserve conservation |
| `transfer_preserves_well_formed` | All four combos preserve well_formed |
| `mint_increases_supply` | `do_mint = inr st' → st'.total_supply = st.total_supply + amount` |
| `burn_decreases_supply` | `do_burn = inr st' → st'.total_supply = st.total_supply − amount` |
| `move_preserves_supply` | `do_move = inr st' → st'.total_supply = st.total_supply` |
| `move_debits_sender` | `src ≠ dst → do_move = inr st' → src balance decreases by amount` |
| `move_credits_receiver` | `src ≠ dst → do_move = inr st' → dst balance increases by amount` |
| `burn_fails_insufficient` | `ledger_get st.balances c < amount → 0 ≤ amount → ∃ e, do_burn = inl e` |

**Concrete examples** (`TokenConsistency.v`, 9 items):

| Name | Description |
|------|-------------|
| `empty_state_conservation` | `conservation empty_state` |
| `empty_state_well_formed` | `well_formed empty_state` |
| `spec_is_inhabited` | `∃ st, conservation st ∧ well_formed st` |
| `ex_mint_10` | `do_mint empty_state 0 10 = inr {balances=[(0,10)]; total_supply=10}` |
| `ex_burn_5` | `do_burn {(0,10)} 0 5 = inr {(0,5); ts=5}` |
| `ex_move_3` | `do_move {(0,10)} 0 1 3 = inr {(1,3);(0,7); ts=10}` |
| `ex_burn_fails` | `do_burn {(0,3)} 0 5 = inl (InsufficientBalance 0 3 5)` |
| `ex_move_fails` | `do_move {(0,2)} 0 1 5 = inl (InsufficientBalance 0 2 5)` |
| `ex_sequence` | Mint(100)→move(40)→burn(40): `ts=60`, `bal[0]=60` |

### Extraction

The model (`TokenTypes.v`) is extracted to `extraction/TokenTypes.ml` via
`Extraction Library TokenTypes`.  Key extraction choices:

- `Z → int` via explicit `Extract Inductive Z` directives (not `ExtrOcamlZInt`)
- `sum → tres_result` via a hand-written shim (`extraction/token_model_shims.ml`)
  to avoid the `result` type parameter order mismatch
- `ExtrOcamlBasic` handles `bool`, `list`, `option`, `prod` without override

The generated file is the executable oracle for the QCheck PBT suite.

### Property-Based Tests

**`test/test_token_spec.ml`** — 13 tests, 1000–2000 cases each:

| Test | Property | Cases |
|------|----------|-------|
| `mint_preserves_invariants` | conservation ∧ non-negativity after mint | 1000 |
| `burn_preserves_invariants` | conservation ∧ non-negativity after burn | 1000 |
| `move_preserves_invariants` | conservation ∧ non-negativity after move | 1000 |
| `move_preserves_total_supply` | `total_supply` unchanged by move | 1000 |
| `mint_increases_supply_by_amount` | `st'.total_supply = st.total_supply + amount` | 1000 |
| `burn_decreases_supply_by_amount` | `st'.total_supply = st.total_supply − amount` | 1000 |
| `burn_fails_iff_insufficient_balance` | `Err ↔ balance < amount` | 1000 |
| `transfer_preserves_invariants` | all four `giver × receiver` combos preserve invariants | 2000 |
| `example_mint_10` | ground-term regression | 1 |
| `example_burn_5` | ground-term regression | 1 |
| `example_move_3` | ground-term regression | 1 |
| `example_burn_fails` | ground-term regression | 1 |
| `example_move_fails` | ground-term regression | 1 |

**`test/integration/test_token_model_conformance.ml`** — 6 integration conformance tests:

| Test | Rocq example | Verified outcome |
|------|-------------|-----------------|
| TC1 | `ex_mint_10` | balance = 10, total_supply += 10 |
| TC2 | `ex_burn_5` | balance = 5, total_supply -= 5 |
| TC3 | `ex_move_3` | A = 7, B = 3, total_supply unchanged |
| TC4 | `ex_burn_fails` | `Balance_too_low` when balance 3 < amount 5 |
| TC5 | `ex_move_fails` | `Balance_too_low` when balance 2 < amount 5 |
| TC6 | `ex_sequence` | mint→move→burn: A = 60, total_supply = initial + 60 |

---

## Build Instructions

**Prerequisites (Rocq switch)**: opam switch `rocq` with Rocq 9.x; `qcheck-core ≥ 0.26`.

```bash
# Compile Rocq theories and run extraction
cd src/proto_alpha/lib_protocol/test/formal/token
opam exec --switch rocq -- make

# Run QCheck PBT (13 tests)
dune exec src/proto_alpha/lib_protocol/test/formal/token/test/test_token_spec.exe
```

**Prerequisites (integration conformance)**: full Octez dev environment.

```bash
# Run integration conformance tests (6 tests)
dune exec src/proto_alpha/lib_protocol/test/integration/main.exe -- \
  --file test_token_model_conformance.ml
```

---

## Remaining Work

| Item | Priority | Notes |
|------|----------|-------|
| Exhaustive conformance PBT against `token.ml` | Medium | 6 fixed tests cover ground-term examples; a random-input PBT (like `pbt/proto_check/` in the old branch) would give broader coverage of the production code path |
| Proof of `Well_formed → conservation` initialization | Low | Currently assumed as precondition; a proof from `empty_state` would make the chain self-contained |
| `transfer_n` coverage | Low | The Rocq model has no `transfer_n` analogue; the multi-giver case in `token.ml` is not formally verified |
| `Z → int` overflow in extraction | Low | Proofs hold for unbounded integers; overflow not modelled; relevant only for very large balances |
