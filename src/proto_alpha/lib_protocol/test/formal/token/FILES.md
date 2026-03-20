# FILES.md — Token/Tez Transfer Formal Specification

## Dependency graph

```
TokenTypes.v
    └── TokenSemantics.v
            └── TokenProofs.v
                    ├── TokenConsistency.v
                    └── TokenExtraction.v
                                └── extraction/token_model.ml  (.mli)
                                            ├── pbt/test_token_model.ml  (property PBT)
                                            └── pbt/proto_check/test_proto_check.ml  (proto conformance PBT)
                                                        ^
                                                        │ called against
                                                proto_alpha Token.transfer  (live alpha context)
```

---

## `theories/TokenTypes.v`

**Purpose**: Abstract type taxonomy for `token.ml` participant types.

### Inductive types

| Name | Constructors | Mirrors OCaml |
|------|-------------|---------------|
| `minter` | `Invoice`, `Bootstrap`, `Initial_commitments`, `Revelation_rewards`, `Attesting_rewards`, `Baking_rewards`, `Baking_bonuses`, `Dal_attesting_rewards`, `Minted`, `Liquidity_baking_subsidies`, `Sc_rollup_refutation_rewards` (11) | `infinite_source` |
| `burner` | `Storage_fees`, `Double_signing_punishments`, `Lost_attesting_rewards`, `Lost_dal_attesting_rewards`, `Sc_rollup_refutation_punishments`, `Burned` (6) | `infinite_sink` |
| `giver C` | `From_minter : minter -> giver`, `From_container : C -> giver` | `giver` |
| `receiver C` | `To_burner : burner -> receiver`, `To_container : C -> receiver` | `receiver` |

### Definitions (in `Section TokenTypes`, `Variable C : Type`)

| Name | Type | Description |
|------|------|-------------|
| `is_from_minter` | `giver C -> bool` | `true` iff giver is a minter |
| `is_to_burner` | `receiver C -> bool` | `true` iff receiver is a burner |
| `giver_container_opt` | `giver C -> option C` | `Some c` iff giver is `From_container c` |
| `receiver_container_opt` | `receiver C -> option C` | `Some c` iff receiver is `To_container c` |
| `ledger` | `C -> Z` | Balance function |
| `ledger_non_neg` | `ledger -> Prop` | All balances ≥ 0 |
| `token_state` | `{ts_supply : Z; ts_ledger : ledger}` | Protocol state snapshot |
| `state_non_neg` | `token_state -> Prop` | Supply and all balances ≥ 0 |

### `Arguments` declarations

All constructors and definitions have `{C}` made implicit so they can be used without explicit type annotation.

---

## `theories/TokenSemantics.v`

**Purpose**: Abstract transfer semantics mirroring `token.ml`'s `spend`, `credit`, `transfer`, `transfer_n`.

### Section variables

```
Variable C : Type.
Hypothesis C_eq_dec : forall c1 c2 : C, {c1 = c2} + {c1 <> c2}.
```

### Definitions

| Name | Signature | Description |
|------|-----------|-------------|
| `ledger_credit` | `ledger -> C -> Z -> ledger` | Add amount to container's balance |
| `ledger_debit` | `ledger -> C -> Z -> ledger` | Subtract amount from container's balance |
| `spend` | `token_state -> giver C -> Z -> option token_state` | Mint (minter path) or debit with balance check |
| `credit` | `token_state -> receiver C -> Z -> option token_state` | Burn with supply check (burner path) or credit |
| `transfer` | `token_state -> giver C -> receiver C -> Z -> option token_state` | `spend` then `credit` |
| `spend_all` | `token_state -> list (giver C × Z) -> option (token_state × Z)` | Fold over givers, accumulate total |
| `transfer_n` | `token_state -> list (giver C × Z) -> receiver C -> option token_state` | `spend_all` then `credit` with total; nil list is a no-op |
| `supply_delta` | `giver C -> receiver C -> Z -> Z` | `(if minter then amount else 0) - (if burner then amount else 0)` |
| `total_from_ledger` | `ledger -> list C -> Z` | `fold_left (fun acc c => acc + l c) containers 0` |
| `supply_invariant` | `token_state -> list C -> Prop` | `(∀ c ∉ containers, l c = 0) ∧ supply = total_from_ledger l containers` |

### Key design decisions

- `spend_all` skips zero-amount entries (`if amt =? 0 then recurse else ...`) mirroring OCaml's `List.filter (fun (_, a) -> a <> 0)`.
- `transfer_n` with `nil` returns `Some s` (no-op), consistent with the OCaml early-return guard.
- All functions return `option token_state`; `None` means the guard failed (insufficient balance or supply).

---

## `theories/TokenProofs.v`

**Purpose**: Machine-verified proofs of all conservation properties.

### Section and notation setup

```
Section TokenProofs.
Variable C : Type.
Hypothesis C_eq_dec : forall c1 c2 : C, {c1 = c2} + {c1 <> c2}.
Local Notation spend      := (@spend      C C_eq_dec).
Local Notation credit     := (@credit     C C_eq_dec).
Local Notation transfer   := (@transfer   C C_eq_dec).
Local Notation spend_all  := (@spend_all  C C_eq_dec).
Local Notation transfer_n := (@transfer_n C C_eq_dec).
```

### Supporting lemmas — `fold_left` infrastructure

| Name | Statement (informal) | Proof strategy |
|------|---------------------|----------------|
| `fold_left_add_init_gen` | `fold_left (acc + f x) l n = fold_left (acc + f x) l 0 + n` (for any element type `A`) | Induction on `l` |
| `fold_left_add_init` | Same, specialised to `l : list C` | Delegates to `fold_left_add_init_gen` |
| `fold_left_congr_gen` | Pointwise-equal functions give equal fold sums (general init) | Induction on `l` |
| `fold_left_congr` | Same, with init = 0 | Delegates to `fold_left_congr_gen` |
| `fold_left_add_split` | `fold (f + g) = fold f + fold g` | Induction using `fold_left_add_init` |
| `fold_left_sub_split` | `fold (f - g) = fold f - fold g` | Induction using `fold_left_add_init` |
| `fold_left_zero` | `fold_left (acc + 0) l 0 = 0` | Induction on `l` |
| `fold_indicator_eq` | Sum of `if C_eq_dec c c0 then delta else 0` over NoDup list containing `c0` = `delta` | Induction; uses `fold_left_zero` for the complement |
| `fold_indicator_eq_amount` | Alias of `fold_indicator_eq` with explicit `amount` | Alias |
| `fold_left_update_one` | `total_from_ledger (ledger_credit l c0 delta) cs = total_from_ledger l cs + delta` (when `c0 ∈ cs`, NoDup) | Uses `fold_left_add_split + fold_indicator_eq` |

### Helper definitions

| Name | Type | Description |
|------|------|-------------|
| `minted_contrib` | `(giver C × Z) -> Z` | `if is_from_minter g then amt else 0` |
| `amount_contrib` | `(giver C × Z) -> Z` | `if amt = 0 then 0 else amt` (mirrors the OCaml filter) |
| `sum_minted` | `list (giver C × Z) -> Z` | `fold_left (acc + minted_contrib p) givers 0` |
| `sum_amounts` | `list (giver C × Z) -> Z` | `fold_left (acc + amount_contrib p) givers 0` |

### Primitive lemmas

| Name | Statement |
|------|-----------|
| `spend_supply_delta` | `spend s g amount = Some s' → s'.ts_supply = s.ts_supply + (if is_from_minter g then amount else 0)` |
| `credit_supply_delta` | `credit s r amount = Some s' → s'.ts_supply = s.ts_supply - (if is_to_burner r then amount else 0)` |

### Top-level theorems

| Name | Statement |
|------|-----------|
| `transfer_supply_delta` | `transfer s g r amount = Some s' → s'.ts_supply = s.ts_supply + supply_delta g r amount` |
| `transfer_balance_delta` | `transfer s g r amount = Some s' → ∀ c, s'.ts_ledger c = s.ts_ledger c + rcv_ind c - gvr_ind c` |
| `spend_all_supply_delta` | `spend_all s givers = Some (s', total) → s'.ts_supply = s.ts_supply + sum_minted givers ∧ total = sum_amounts givers` |
| `transfer_n_supply_delta` | `transfer_n s givers r = Some s' → s'.ts_supply = s.ts_supply + sum_minted givers - (if is_to_burner r then sum_amounts givers else 0)` |
| `total_from_ledger_after_transfer` | (supporting) `transfer s g r amount = Some s' → total_from_ledger s'.ts_ledger cs = total_from_ledger s.ts_ledger cs + rcv_match - gvr_match` |
| `transfer_supply_invariant` | `transfer s g r amount = Some s' → NoDup cs → supply_invariant s cs → g ∈ cs → r ∈ cs → supply_invariant s' cs` |

**Admitted proofs**: 0

---

## `theories/TokenConsistency.v`

**Purpose**: Concrete examples and `Print Assumptions` audit.

### Concrete container type

```coq
Inductive example_container := Alice | Bob | Fees.
```

### Examples

| Name | Transfer | Property checked |
|------|----------|-----------------|
| `ex_alice_to_bob_succeeds` | Alice → Bob, 100 | Result is `Some _` |
| `ex_alice_to_bob_supply` | Alice → Bob, 100 | Supply remains 1000 |
| `ex_mint_to_alice_supply` | Baking_rewards → Alice, 50 | Supply increases to 1050 |
| `ex_burn_supply` | Alice → Storage_fees, 10 | Supply decreases to 990 |
| `ex_mint_burn_net_zero` | Sc_rollup_rewards → Double_signing, any | Supply unchanged |
| `supply_invariant_witness` | — | `supply_invariant s0 [Alice;Bob;Fees]` holds |
| `supply_invariant_preserved` | Alice → Bob, 100 | Invariant preserved across transfer |

### Print Assumptions results

```
transfer_supply_delta      → Closed under the global context
transfer_balance_delta     → Closed under the global context
transfer_n_supply_delta    → Closed under the global context
transfer_supply_invariant  → Closed under the global context
```

Zero admitted axioms. No use of functional extensionality or classical logic.

---

## `theories/TokenExtraction.v`

**Purpose**: Instantiate the parameterised model at `container_tag` and extract to OCaml.

### `container_tag` inductive

8 constructors mirroring `token.ml`'s `container` type:

| Constructor | Mirrors OCaml |
|-------------|---------------|
| `CT_Contract` | `Contract` |
| `CT_Collected_commitments` | `Collected_commitments` |
| `CT_Frozen_deposits` | `Frozen_deposits` |
| `CT_Unstaked_frozen_deposits` | `Unstaked_frozen_deposits` |
| `CT_CLST_deposits` | `CLST_deposits` |
| `CT_CLST_redeemed_frozen_deposits` | `CLST_redeemed_frozen_deposits` |
| `CT_Block_fees` | `Block_fees` |
| `CT_Frozen_bonds` | `Frozen_bonds` |

### Instantiated definitions

| Rocq name | Extracted as |
|-----------|-------------|
| `@spend container_tag` | `ct_spend` |
| `@credit container_tag` | `ct_credit` |
| `@transfer container_tag` | `ct_transfer` |
| `@transfer_n container_tag container_tag_eq_dec` | `ct_transfer_n` (eq_dec baked in) |

### Extraction directives

- `Extraction Language OCaml`
- `ExtrOcamlZInt`: maps `Z → int`
- `ExtrOcamlBasic`: maps `list`, `option`, `bool`
- `Set Extraction AccessOpaque`: allows extraction of `container_tag_eq_dec` body

---

## `extraction/token_model.ml` and `extraction/token_model.mli`

**Generated by**: `make -f Makefile.coq theories/TokenExtraction.vo`

### Key types (OCaml)

```ocaml
type minter = Invoice | Bootstrap | ... | Sc_rollup_refutation_rewards   (* 11 constructors *)
type burner = Storage_fees | ... | Burned                                  (* 6 constructors *)
type 'c giver = From_minter of minter | From_container of 'c
type 'c receiver = To_burner of burner | To_container of 'c
type 'c ledger = 'c -> int
type 'c token_state = { ts_supply : int; ts_ledger : 'c ledger }
type container_tag = CT_Contract | ... | CT_Frozen_bonds                   (* 8 constructors *)
type ct_state   = container_tag token_state
type ct_giver   = container_tag giver
type ct_receiver = container_tag receiver
```

### Key functions (OCaml)

| Function | Signature | Note |
|----------|-----------|------|
| `container_tag_eq_dec` | `container_tag -> container_tag -> bool` | Equality decision |
| `spend` | `('c -> 'c -> bool) -> 'c token_state -> 'c giver -> int -> 'c token_state option` | Generic; eq_dec explicit |
| `credit` | `('c -> 'c -> bool) -> 'c token_state -> 'c receiver -> int -> 'c token_state option` | Generic |
| `transfer` | `('c -> 'c -> bool) -> 'c token_state -> 'c giver -> 'c receiver -> int -> 'c token_state option` | Generic |
| `ct_transfer_n` | `ct_state -> (ct_giver * int) list -> ct_receiver -> ct_state option` | eq_dec baked in |
| `supply_delta` | `'c giver -> 'c receiver -> int -> int` | `mint - burn` |
| `sum_minted` | `('c giver * int) list -> int` | Sum of minted amounts |
| `sum_amounts` | `('c giver * int) list -> int` | Sum of non-zero amounts |

### Correctness note

`Z` is extracted to `int` (63-bit on 64-bit platforms). The Rocq proofs hold for unbounded integers; integer overflow is not modelled or tested.

---

## `extraction/dune`

```dune
(library
 (name token_model)
 (wrapped false)
 (flags (:standard -w -26-39)))
```

- `wrapped false`: the extracted file uses flat module structure; wrapping would break the `open Token_model` pattern.
- `-w -26-39`: suppress warnings 26 (unused module binding) and 39 (unused functor parameter) common in Rocq-extracted code.

---

## `pbt/test_token_model.ml`

**Purpose**: QCheck property-based tests against the extracted oracle.

### Generators

| Generator | Type | Description |
|-----------|------|-------------|
| `gen_minter` | `minter Gen.t` | Uniform over 11 constructors |
| `gen_burner` | `burner Gen.t` | Uniform over 6 constructors |
| `gen_container` | `container_tag Gen.t` | Uniform over 8 constructors |
| `gen_giver` | `ct_giver Gen.t` | 1:3 minter:container ratio |
| `gen_receiver` | `ct_receiver Gen.t` | 1:3 burner:container ratio |
| `gen_amount` | `int Gen.t` | `[0, 1000]` |
| `gen_state` | `ct_state Gen.t` | Random balances `[0,500]` per container; supply = sum |
| `gen_giver_amount_list` | `(ct_giver × int) list Gen.t` | 0–5 pairs |

### Properties

| Test name | Property | Cases |
|-----------|----------|-------|
| `transfer_supply_delta` | `transfer = Some s' → s'.ts_supply = s.ts_supply + supply_delta g r amount` | 2000 |
| `transfer_balance_delta` | `transfer = Some s' → ∀ c, s'.ts_ledger c = s.ts_ledger c + rcv_delta c - gvr_delta c` | 2000 |
| `transfer_n_supply_delta` | `transfer_n = Some s' → s'.ts_supply = s.ts_supply + sum_minted - (if burner then sum_amounts else 0)` | 2000 |
| `no_negative_balance` | `transfer = Some s' → ∀ c, s'.ts_ledger c ≥ 0 ∧ s'.ts_supply ≥ 0` | 2000 |

All 4 tests pass as of the current build.

---

## `pbt/proto_check/test_proto_check.ml`

**Purpose**: Proto_alpha conformance PBT — model-checks the real `Token.transfer`
from `proto_alpha` against the extracted Rocq oracle.  Requires full Octez dev
environment (`TOKEN_PROTO_CHECK=true dune test ...`).

### Shim functions

| Function | Purpose |
|----------|---------|
| `proto_minter : minter -> [< Token.giver]` | Maps extracted `minter` → protocol `infinite_source` |
| `proto_burner : burner -> [< Token.receiver]` | Maps extracted `burner` → protocol `infinite_sink` (parameterised sinks use `fixed_pkh`) |
| `proto_giver : ct_giver -> [< Token.giver]` | Delegates to `proto_minter` or maps `CT_Block_fees` |
| `proto_receiver : ct_receiver -> [< Token.receiver]` | Delegates to `proto_burner` or maps `CT_Block_fees` |

### Test structure

A single `base_ctxt : Alpha_context.t` is created once at module initialisation with
a bootstrap account, then reused (immutable context) across all 500 test cases.  Each
case:
1. Pre-funds `Block_fees` by `init_fees` mutez (`Minted → Block_fees`).
2. Reads `Total_supply` and `Block_fees` balance to build the matching model state.
3. Calls `ct_transfer` (pure) and `Token.transfer` (async, in-protocol).
4. Compares outcomes.

### Properties

| Test name | Property | Cases |
|-----------|----------|-------|
| `proto_check_transfer` | `Token.transfer` and `ct_transfer` agree on success/failure; when both succeed, `Total_supply` = `model_state'.ts_supply` and `Block_fees` balance = `model_state'.ts_ledger CT_Block_fees` | 500 |

**Vacuous cases**: model predicts success but protocol fails (`Some _, Error _`) are
treated as passing — the model over-approximates (no level checks, no gas).  The only
failing case is `None, Ok _` — model predicts failure but protocol succeeds.

---

## `pbt/dune`

```dune
; Exclude proto_check subdirectory from the default build (requires full Octez dev env).
(dirs :standard \ proto_check)

; Pure-model PBT: runs in any environment with token_model and qcheck.
(test
 (name test_token_model)
 (libraries token_model qcheck))
```

## `pbt/proto_check/dune`

```dune
; Proto conformance PBT: model-checks Token.transfer (proto_alpha) against
; the extracted Rocq model. Requires full Octez dev environment.
; Enable with: TOKEN_PROTO_CHECK=true dune build/test ...
(test
 (name test_proto_check)
 (enabled_if (<> false %{env:TOKEN_PROTO_CHECK=false}))
 (libraries token_model tezos-protocol-alpha.protocol
            octez-protocol-alpha-libs.test-helpers octez-libs.base qcheck)
 (flags (:standard) (-w -26-39)
  -open Tezos_base.TzPervasives
  -open Tezos_protocol_alpha
  -open Tezos_alpha_test_helpers))
```

---

## `Makefile`

```makefile
ROCQ := rocq
all: rocq
rocq: Makefile.coq
	$(MAKE) -f Makefile.coq
Makefile.coq: _CoqProject
	$(ROCQ) makefile -f _CoqProject -o Makefile.coq
clean:
	$(MAKE) -f Makefile.coq clean 2>/dev/null || true
	rm -f Makefile.coq Makefile.coq.conf
```

---

## `_CoqProject`

```
-R theories TokenSpec
theories/TokenTypes.v
theories/TokenSemantics.v
theories/TokenProofs.v
theories/TokenConsistency.v
theories/TokenExtraction.v
```

The `-R theories TokenSpec` flag registers the `theories/` directory under the logical name `TokenSpec`, so theories import each other as `From TokenSpec Require Import TokenTypes`.
