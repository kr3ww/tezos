# STATUS.md — Token/Tez Transfer Formal Specification

## Summary

The Token formal specification provides machine-checked proofs of tez conservation
properties and a two-tier property-based test infrastructure for validating the
extracted model.  All Rocq proofs are complete with **zero admitted proofs** and **no
extra axioms**.  All PBT tests pass.  The specification includes a live conformance
test that model-checks the real `Token.transfer` from `proto_alpha` against the
extracted Rocq oracle.

---

## Completed

### Rocq Formal Proofs

All `.v` files compile under Rocq 9.x.  `Print Assumptions` on every top-level theorem
reports "Closed under the global context" — no admitted proofs, no functional
extensionality, no classical axioms beyond what `ZArith` and `List` require.

**Supporting infrastructure** (10 lemmas):

| Lemma | Statement |
|-------|-----------|
| `fold_left_add_init_gen` | `fold_left (acc + f x) l n = fold_left ... l 0 + n` (any element type) |
| `fold_left_add_init` | Same, specialised to `list C` |
| `fold_left_congr_gen` | Pointwise-equal functions give equal folds (general init) |
| `fold_left_congr` | Same, init = 0 |
| `fold_left_add_split` | `fold (f + g) l 0 = fold f l 0 + fold g l 0` |
| `fold_left_sub_split` | `fold (f - g) l 0 = fold f l 0 - fold g l 0` |
| `fold_left_zero` | `fold_left (acc + 0) l 0 = 0` |
| `fold_indicator_eq` | Sum of `if c = c0 then δ else 0` over a NoDup list = `δ` |
| `fold_indicator_eq_amount` | Alias of above with explicit `amount` |
| `fold_left_update_one` | `total_from_ledger (ledger_credit l c0 δ) cs = total_from_ledger l cs + δ` |

**Primitive lemmas** (2):

| Lemma | Statement |
|-------|-----------|
| `spend_supply_delta` | `spend s g amount = Some s' → s'.ts_supply = s.ts_supply + (if minter then amount else 0)` |
| `credit_supply_delta` | `credit s r amount = Some s' → s'.ts_supply = s.ts_supply - (if burner then amount else 0)` |

**Top-level theorems** (6):

| Theorem | Statement |
|---------|-----------|
| `transfer_supply_delta` | `transfer s g r amount = Some s' → s'.ts_supply = s.ts_supply + supply_delta g r amount` |
| `transfer_balance_delta` | `transfer s g r amount = Some s' → ∀ c, s'.ts_ledger c = s.ts_ledger c + rcv_ind c - gvr_ind c` |
| `spend_all_supply_delta` | `spend_all s givers = Some (s', total) → s'.ts_supply = s.ts_supply + sum_minted givers ∧ total = sum_amounts givers` |
| `transfer_n_supply_delta` | `transfer_n s givers r = Some s' → s'.ts_supply = s.ts_supply + sum_minted givers - (if burner then sum_amounts else 0)` |
| `total_from_ledger_after_transfer` | `transfer s g r amount = Some s' → total_from_ledger s'.ts_ledger cs = total_from_ledger s.ts_ledger cs + rcv_match - gvr_match` |
| `transfer_supply_invariant` | `transfer s g r amount = Some s' → NoDup cs → supply_invariant s cs → g ∈ cs → r ∈ cs → supply_invariant s' cs` |

**Concrete examples** (`TokenConsistency.v`, 7 examples):

| Example | Description |
|---------|-------------|
| `ex_alice_to_bob_succeeds` | Alice → Bob transfer of 100 returns `Some _` |
| `ex_alice_to_bob_supply` | Supply stays 1000 after container→container |
| `ex_mint_to_alice_supply` | Supply becomes 1050 after mint of 50 |
| `ex_burn_supply` | Supply becomes 990 after burn of 10 |
| `ex_mint_burn_net_zero` | Mint-then-burn: supply unchanged for any amount |
| `supply_invariant_witness` | `supply_invariant s0 [Alice;Bob;Fees]` is satisfiable |
| `supply_invariant_preserved` | Invariant holds for `s'` after Alice→Bob |

### Extraction

The abstract model is instantiated at `container_tag` (8 constructors) and extracted
to `extraction/token_model.ml` via `ExtrOcamlZInt` (`Z → int`).  The generated file
is the executable oracle for both PBT suites.

### Property-Based Tests

**5 tests total** (4 in rocq switch + 1 proto conformance in full Octez env):

**`pbt/test_token_model.ml`** — property conformance (4 tests × 2000 cases):

| Test | Property |
|------|----------|
| `transfer_supply_delta` | `s'.ts_supply = s.ts_supply + supply_delta g r amount` |
| `transfer_balance_delta` | `s'.ts_ledger c = s.ts_ledger c + rcv_delta c - gvr_delta c` for all `c` |
| `transfer_n_supply_delta` | `s'.ts_supply = s.ts_supply + sum_minted - (burner? sum_amounts : 0)` |
| `no_negative_balance` | `∀ c, s'.ts_ledger c ≥ 0 ∧ s'.ts_supply ≥ 0` |

**`pbt/proto_check/test_proto_check.ml`** — proto_alpha conformance (1 test × 500 cases):

| Test | Property |
|------|----------|
| `proto_check_transfer` | `Token.transfer` (proto_alpha) and `ct_transfer` (Rocq oracle) agree on success/failure and on `Total_supply` and `Block_fees` balance when both succeed |

This test calls the real `Token.transfer` from `proto_alpha` using a live alpha context
and compares the outcome to the extracted Rocq oracle.  Requires the full Octez dev
environment.  Run with:
```bash
TOKEN_PROTO_CHECK=true dune test src/proto_alpha/lib_protocol/test/formal/token/pbt/proto_check/
```

---

## Build Instructions

**Prerequisites (Rocq switch)**: opam switch `rocq` with OCaml 4.14.x and Rocq 9.x; `qcheck` 0.27.

```bash
# Compile Rocq theories and run extraction
cd src/proto_alpha/lib_protocol/test/formal/token
make

# Run property PBT (4 tests)
opam exec -- dune exec src/proto_alpha/lib_protocol/test/formal/token/pbt/test_token_model.exe -- --verbose

# Or run via dune test (rocq switch)
opam exec -- dune test src/proto_alpha/lib_protocol/test/formal/token/pbt/
```

**Prerequisites (proto conformance)**: full Octez dev environment (OCaml 4.14, all Octez deps).

```bash
# Run proto_alpha conformance PBT (1 test × 500 cases)
TOKEN_PROTO_CHECK=true dune test src/proto_alpha/lib_protocol/test/formal/token/pbt/proto_check/
```

---

## Remaining Work

| Item | Priority | Notes |
|------|----------|-------|
| Extend PBT to test `supply_invariant` dynamically | Medium | Requires tracking the cover set across operations; currently only tested via Rocq proofs |
| Model gas accounting | Low | Gas failure is a separate concern; conservation holds whenever the operation succeeds |
| Address-parameterised `container` type | Medium | The PBT uses abstract tags; a version using contract addresses would require generating addresses |
| Theorem: `transfer_n` respects `supply_invariant` | Medium | Analogue of `transfer_supply_invariant` for the multi-giver case; not yet proved |
| `ledger_non_neg` preservation | Low | Prove that spend/credit preserve non-negativity under the existing guards |
