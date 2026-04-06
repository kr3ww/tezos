# Token Formal Spec — JOURNAL

Chronological development record for the formal experiments benchmark.
Project: **Token** (first of four benchmark projects).

---

## Session 1 — 2026-04-03

### Phase T1: Abstract model (`TokenTypes.v`)

**Goal**: Transcribe the three-account architecture from `token.mli` into Rocq.

Defined:
- `address = Z`, `ledger = list (address * Z)`, `token_state` record.
- `ledger_get` (total function, returns 0 for absent keys), `ledger_set` (prepend + filter).
- `ledger_sum` via `fold_right`.
- `do_mint`, `do_burn`, `do_move`, `transfer`.
- `conservation` and `well_formed` invariants.
- Eleven supporting lemmas for the ledger primitives, including:
  - `ledger_get_set_same`, `ledger_get_set_other` — get-after-set laws.
  - `ledger_sum_filter_remove`, `ledger_sum_set_update` — sum update equations.
  - `NoDup_ledger_set` — structural invariant preservation.
  - `nonneg_ledger_set`, `ledger_sum_nonneg`, `ledger_get_le_sum`, `ledger_get_nonneg` —
    non-negativity family.

**Bottleneck**: The `ledger_set_twice` lemma (used in the `src = dst` branch of
`move_preserves_conservation`) was initially missing and had to be added:
```coq
Lemma ledger_set_twice : forall l a v1 v2,
    ledger_set (ledger_set l a v1) a v2 = ledger_set l a v2.
```
Proof: induction on `l`; case split on `Z.eqb k a`.

### Phase T2: Conservation + well-formedness proofs (`TokenProofs.v`)

**Goal**: Prove both invariants are preserved by all operations, zero Admitted.

Mint and burn were straightforward via `ledger_sum_set_update`.

Move required three sub-problems:
1. **`ledger_sum_double_set` lemma**: Two consecutive `ledger_set` calls (src, then dst)
   applied twice `ledger_sum_set_update`, with `ledger_get_set_other` to show the dst
   read from the intermediate ledger equals the original dst value (for `src ≠ dst`).
2. **`src = dst` branch**: Proved by `ledger_set_twice` + `Z.sub_add` + single
   `ledger_sum_set_update`.
3. **Opaque let-bindings**: `do_move` uses internal `let src_bal`, `let l1`, `let dst1`.
   Required `change` to materialize the concrete term before rewrites could proceed.

**Key fix during `move_preserves_conservation`**:
- `unfold dst1` alone was insufficient — `l1` remained opaque. Needed `unfold dst1, l1`.
- In the `src ≠ dst` branch, `src_bal` also needed unfolding: `unfold dst1, l1, src_bal`.

**Key fix for `ledger_sum_double_set`**:
- Hypothesis orientation: changed `ledger_get l src >= amount` to `amount <= ledger_get l src`
  to match the `Z.ltb_ge`-derived hypothesis in the callers.

### Phase T3: Semantic properties (`TokenSemantics.v`)

**Goal**: Prove what each operation does (supply delta, balance delta, failure conditions).

Supply and supply-preservation theorems: trivial from `injection` + `reflexivity`.

Balance theorems for mint/burn: `ledger_get_set_same` and `ledger_get_set_other` after
`injection` and `simpl`.

Balance theorems for move (`move_debits_sender`, `move_credits_receiver`): required `change`
tactic (same opaque let-binding issue as in `TokenProofs.v`). Proof pattern:
```coq
injection Hmove as Hmove. subst.
change (ledger_get
  (ledger_set (ledger_set st.(balances) src ...) dst ...) src = ...).
rewrite ledger_get_set_other.
- apply ledger_get_set_same.
- intro Heq. apply Hne. symmetry. exact Heq.
```

Failure theorems: destruct on `<? 0`, then on balance guard; `lia` closes.

### Phase T4: Consistency witnesses (`TokenConsistency.v`)

Ground-term examples all proved by `reflexivity` (kernel-level computation).
`spec_is_inhabited` proved from `empty_state_conservation` and `empty_state_well_formed`.

**Axiom audit**: `Print Assumptions` on six top-level theorems — all return
"Closed under the global context". Zero Admitted, zero extra axioms.

### Phase T5: Extraction pipeline (`TokenExtraction.v`)

**Attempt 1**: Used `ExtrOcamlZInt`. Failed — generated code contained `open BinInt` and
`open Datatypes` which are not available OCaml modules.

**Attempt 2**: Manual `Extract Inductive Z => "int" [...]` + all arithmetic constants.
Initially also extracted `list`, `bool`, `option`, `prod` — these shadowed `ExtrOcamlBasic`
and caused `ledger_set` to return wrong type.

**Attempt 3** (final): Used `ExtrOcamlBasic` for `bool`/`list`/`option`/`prod`; added
only `Z`, `positive`, `N`, `nat` manual extractions; removed all redundant overrides.

**`sum → tres_result`**: OCaml `result` has inverted parameter order relative to Rocq `sum`.
Mapped to custom `tres_result` with `Err`/`Val` constructors in `token_model_shims.ml`.

**`List.fold_right` argument order**: OCaml is `(f, list, init)` but Rocq generates
`(f, init, list)`. Fixed with argument-swap lambda in `Extract Inlined Constant`.

### Phase T6: OCaml extraction build (`extraction/dune`)

**Attempt 1**: Single library for both `token_model_shims` and `TokenTypes`. Failed —
circular `-open Token_model_shims` applied before the shim's interface was resolved.

**Attempt 2** (final): Split into two libraries:
- `token_model_shims` (no flags, just the shim)
- `token_model` (depends on `token_model_shims`, uses `-open Token_model_shims`)

### Phase T7: QCheck PBT suite (`test/test_token_spec.ml`)

**Generators**: `gen_state` mints to 1–5 random accounts to produce well-formed states.

**Arbitraries vs. Gen**: `QCheck.(triple/quad)` expect `'a arbitrary`, not `Gen.t`.
Built `arb_state`, `arb_address`, `arb_amount` via `QCheck.make ~print:...`.

**Warning -33**: `(flags (:standard -w -26-33-39))` in `extraction/dune` suppresses
unused-open warnings from extraction artefacts.

**Result**: 13 tests, all pass. `dune exec .../test_token_spec.exe` outputs:
```
random seed: ...
............. (13 tests)
success (ran 13 tests)
```

---

### Phase T8: Integration conformance tests (`test/integration/test_token_model_conformance.ml`)

**Goal**: Close the assurance chain from the Rocq model to production `token.ml`.

Six tests encode the six Rocq ground-term examples from `TokenConsistency.v`
(`ex_mint_10`, `ex_burn_5`, `ex_move_3`, `ex_burn_fails`, `ex_move_fails`,
`ex_sequence`) and run them against the production `Token.transfer` API via
`Block.alpha_context` + `Token.Internal_for_tests.balance`.

**Key design decisions**:
- Amounts are in mutez (matching the model's abstract integers exactly).
- Each test mints initial balances via `Token.transfer ctxt `Minted ...` to set up
  fresh unallocated accounts at the required starting state.
- Total supply is checked relative to `ts_initial`, not as an absolute value
  (the bootstrap account contributes ~4_000_000 tez to the global supply).
- Failure tests use `let*!@ res = Token.transfer ...` to extract the synchronous
  result from the Lwt+context pair, then pass to `Assert.proto_error_with_info`.

**Manifest changes**: Added `test_token_model_conformance` to `product_octez.ml`
under the integration test modules (condition `N.(number >= 025)`), and added the
`test/formal/` directory to the `exclude` function in `main.ml` to avoid manifest
check failures on hand-written dune files.

**Result**: 6/6 tests pass.

---

## Session 2 — 2026-04-06

### Phase T9: Combined invariant, `transfer_n`, overflow (`TokenProofs.v`)

**Goal**: Close the four remaining items from the "Remaining Work" table:
(1) combined invariant initialization; (2) `transfer_n` coverage; (3) overflow modelling.

**New definitions and theorems added to `TokenTypes.v`**:
- `do_spend`, `do_credit` — single-step helpers that update balances only (supply unchanged);
  mirror `token.ml`'s internal debit/credit helpers.
- `spend_fold` — Fixpoint folding `do_spend` over a giver list, accumulating total debited.
- `do_transfer_n` — multi-giver transfer: filter zeros, fold `do_spend`, `do_credit` total
  to receiver.  Semantics match `token.ml`'s `transfer_n`.

**New proofs added to `TokenProofs.v`**:

*Combined invariant*:
- `invariant` (Definition): `conservation ∧ well_formed`.
- `invariant_empty`: `invariant empty_state` — proves the chain is self-contained; no
  external initialization assumption required.
- `invariant_preserved`: `0 ≤ amount → invariant st → transfer = inr st' → invariant st'` —
  single theorem combining both invariant components for all four transfer combos.

*`do_transfer_n` infrastructure*:
- `spend_sum_decreases` / `spend_preserves_well_formed` — characterise a single `do_spend`.
- `credit_sum_increases` / `credit_preserves_well_formed` — characterise a single `do_credit`.
- `spend_fold_inv` — inductive invariant for the fold: sum decreases by total debited,
  total_supply unchanged, total ≥ 0, well_formed preserved.
- `transfer_n_preserves_conservation`, `transfer_n_preserves_well_formed` — main theorems.

*Overflow bound*:
- `no_overflow` (Definition): `total_supply ≤ 2^62`.
- `mint_preserves_no_overflow`, `burn_preserves_no_overflow`, `move_preserves_no_overflow`,
  `transfer_preserves_no_overflow` — all operations preserve the overflow guard when the
  preconditions hold (mint requires headroom).

**Key proof obstacles**:

1. **`spend_fold_inv` base case — `repeat split` splits `well_formed`**: `well_formed` is a
   transparent `Definition` (not `Opaque`), so `repeat split` recurses into it, producing
   6 goals instead of the expected 4 for the invariant tuple.  Fix: replaced `repeat split`
   with `refine (conj _ (conj _ (conj _ _)))` to produce exactly 4 goals.

2. **`spend_fold_inv` — pair injection order in Rocq 9**: `injection H as n1 n2` on
   `(st2, total2) = (st', total)` produced names in an unexpected order.  Fix: used
   `assert (Hst : st2 = st') by congruence` and `assert (Htot : amt + total2 = total)
   by congruence` instead of relying on `injection` name order.

3. **`transfer_n_preserves_*` — `simpl` unfolds `spend_fold` Fixpoint**: `simpl in Htn`
   on a hypothesis containing `spend_fold st (hd :: rest)` unfolds the Fixpoint one step,
   turning the term into a monadic chain that is then too deeply reduced for `rewrite`.
   Fix: used `cbv zeta` (let-reduction only) + `remember sf eqn:Hsf. symmetry in Hsf.`
   (Rocq writes `H : y = X`, not `H : X = y`) + `cbn iota` (reduce the outer match
   without unfolding the Fixpoint again) + `cbn [tok_bind]` (reduce the monadic bind).

4. **`burn_preserves_no_overflow` — `lia` needs named hypothesis**: anonymous
   `destruct (amount <? 0); [discriminate|]` does not introduce a named bound.  `lia`
   cannot prove `ts − amount ≤ 2^62` from `ts ≤ 2^62` without knowing `0 ≤ amount`.
   Fix: added `eqn:Hneg` to the destruct, then `apply Z.ltb_ge in Hneg`.

**Result**: All 9 new proofs compile with zero Admitted, zero extra axioms.
`Print Assumptions` on `invariant_preserved`, `transfer_n_preserves_conservation`, and
`transfer_preserves_no_overflow` all report "Closed under the global context".

---

### Phase T10: Conformance PBT against `token.ml`

**Goal**: Add random-input conformance PBT testing the production `Token.transfer`
directly (no extracted model dependency).

**Design decisions**:

- Used seeded `Random.State` rather than QCheck to avoid a QCheck dependency in the
  integration test tree and to stay within the Tezt framework already used by
  `test_token_model_conformance.ml`.
- 4 tests × 100 iterations each (30 for sequences), all deterministic via per-test seeds.
- Total supply is tracked relative to `ts_initial` (the bootstrap context contributes
  ~4_000_000 tez to the global supply; comparing deltas avoids depending on the exact
  bootstrap amount).
- Success/failure split: `pbt_burn` and `pbt_move` run 50 success + 50 deliberate-failure
  cases per invocation to cover both the happy path and the `Balance_too_low` error path
  in a single test.

**Manifest changes**: Added `test_token_model_conformance_pbt` to `product_octez.ml`
under `("test_token_model_conformance_pbt", N.(number >= 026))` alongside the existing
conformance entry.  `make -C manifest` regenerated the integration test `dune` file.

**Result**: All 4 PBT tests pass.

---

## Benchmark Metrics

| Metric | Value |
|--------|-------|
| Metric | Value |
|--------|-------|
| Theory files | 5 |
| Lines of Rocq (`wc -l theories/*.v`) | 1268 |
| Lines of OCaml — extracted (auto-generated) | 171 (TokenTypes.ml + .mli) |
| Lines of OCaml — hand-written shim | 13 (token_model_shims.ml) |
| Lines of OCaml — QCheck PBT | 202 (test_token_spec.ml) |
| Lines of OCaml — integration conformance | 145 (test_token_model_conformance.ml) |
| Lines of OCaml — conformance PBT | 279 (test_token_model_conformance_pbt.ml) |
| Top-level theorems | 22 |
| Supporting lemmas | 17 (11 in TokenTypes + 6 in TokenProofs) |
| Ground-term examples (Rocq) | 9 |
| PBT tests (QCheck) | 13 |
| Conformance PBT tests (Tezt) | 4 |
| Total PBT cases | ~13 000 + ~380 conformance |
| Integration conformance tests | 6 |
| Admitted | 0 |
| Extra axioms | 0 |
| Extraction attempts | 3 |
| dune library split iterations | 2 |
| Key proof obstacles | 6 (`change` for let-binding opacity; `ledger_set_twice` missing; `repeat split` splits `well_formed`; pair injection order in Rocq 9; `simpl` unfolds Fixpoints; `lia` needs named bound) |

---

## Key Lessons

1. **`change` for opaque let-bindings**: When a function uses internal `let` bindings,
   `injection + subst` leaves opaque names in the goal. `simpl`/`cbn` may partially reduce
   but leave terms in forms that `rewrite` can't match. `change` with the fully-expanded
   concrete term is the reliable workaround.

2. **`ExtrOcamlZInt` is broken** for standalone dune builds: it references OCaml modules
   (`BinInt`, `Datatypes`) that don't exist outside the Rocq/Stdlib opam switch. Use
   explicit `Extract Inductive Z` + constants instead.

3. **`sum` vs. `result` parameter order**: Rocq `sum A B` has `inl : A` for the *left*
   (error) type; OCaml `result` has `Ok : 'a` for the *success* type. These are flipped.
   Use a custom `tres_result` type to avoid silent semantic inversion.

4. **`ExtrOcamlBasic` must not be re-overridden**: Adding `Extract Inductive list` after
   `Require Import ExtrOcamlBasic` shadows the existing extraction and corrupts output.

5. **Two-library dune for extraction**: When the extracted `.mli` references a type from
   a shim, the shim must be a *separate* library that the extraction library depends on.
   A single library with `-open shim` cannot see the shim's own types in the `.mli`.

6. **`ledger_set_twice` needed explicitly**: The `src = dst` branch of
   `move_preserves_conservation` requires collapsing two consecutive `ledger_set` calls
   on the same key. This lemma does not appear in the Rocq stdlib and must be proved locally.

7. **`repeat split` splits transparent Definitions**: If an invariant is a transparent
   `Definition` (not `Opaque`), `repeat split` recurses into it.  Use
   `refine (conj _ (conj _ ...))` to produce exactly the expected number of goals.

8. **`remember X as y eqn:H` gives `H : y = X`** (reversed).  Always add
   `symmetry in H` immediately after to get `H : X = y` before passing `H` to lemmas
   that expect the forward orientation.

9. **`cbv zeta` + `cbn iota` + `cbn [f]` pattern for Fixpoint hypotheses**: To unfold
   a monadic chain inside a hypothesis without also unfolding the Fixpoint itself:
   (1) `cbv zeta` reduces only let-bindings; (2) `cbn iota` reduces the outer match/fix
   one step; (3) `cbn [tok_bind]` reduces the monadic bind.  `simpl` is too aggressive
   and unfolds the Fixpoint prematurely.

10. **`congruence` for pair component extraction**: For goals of the form
    `inr (a, b) = inr (c, d)`, use `assert ... by congruence` rather than
    `injection H as n1 n2` — the name order assigned by `injection` can be
    counterintuitive in Rocq 9 and varies across proof contexts.
