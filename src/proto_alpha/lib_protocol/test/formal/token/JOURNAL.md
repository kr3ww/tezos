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

## Benchmark Metrics

| Metric | Value |
|--------|-------|
| Metric | Value |
|--------|-------|
| Total wall-clock time | _fill in_ |
| Time — T1 abstract model | _fill in_ |
| Time — T2 conservation + wf proofs | _fill in_ |
| Time — T3 semantic proofs | _fill in_ |
| Time — T4 consistency witnesses | _fill in_ |
| Time — T5 extraction pipeline | _fill in_ |
| Time — T6 dune build setup | _fill in_ |
| Time — T7 QCheck PBT suite | _fill in_ |
| Time — T8 integration conformance | _fill in_ |
| Time — doc (STATUS/FILES/METHODOLOGY/JOURNAL) | _fill in_ |
| Interaction count (user↔assistant turns) | _fill in_ |
| Correction count (user redirected approach) | _fill in_ |
| Rework episodes (phases restarted) | _fill in_ |
| Token cost (session delta from `/cost`) | _fill in_ |
| Theory files | 5 |
| Lines of Rocq (`wc -l theories/*.v`) | 927 |
| Lines of OCaml — extracted (auto-generated) | 171 (TokenTypes.ml + .mli) |
| Lines of OCaml — hand-written shim | 13 (token_model_shims.ml) |
| Lines of OCaml — QCheck PBT | 202 (test_token_spec.ml) |
| Lines of OCaml — integration conformance | 145 (test_token_model_conformance.ml) |
| Top-level theorems | 14 |
| Supporting lemmas | 11 |
| Ground-term examples (Rocq) | 6 |
| PBT tests (QCheck) | 13 |
| Total PBT cases | ~13 000 |
| Integration conformance tests | 6 |
| Admitted | 0 |
| Extra axioms | 0 |
| Extraction attempts | 3 |
| dune library split iterations | 2 |
| Key proof obstacles | 2 (`change` for let-binding opacity; `ledger_set_twice` missing) |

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
