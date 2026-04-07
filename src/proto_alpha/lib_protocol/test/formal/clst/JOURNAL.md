# CLST Formal Specification — Development Journal

## 2026-04-07 — Phase 2: 4-layer whitepaper-driven architecture

### What was built

**4-layer Rocq theories** (4 new files, 939 loc):

| File | Lines | Defs/Lemmas | Admitted |
|------|-------|-------------|---------|
| `CLSTSpec.v` | 546 | 42 | 0 |
| `CLSTModel.v` | 182 | 9 | 0 |
| `CLSTRefinement.v` | 143 | 8 | 0 |
| `CLSTModelExtraction.v` | 68 | — | 0 |

**OCaml + dune** (2 updated files):
- `extraction/CLSTModel.ml` (465 loc, auto-generated)
- `test/test_clst_model.ml` (321 loc, 19 QCheck tests — up from 14)

**All 19 PBT tests pass** (`random seed: 418320039`).

### Architecture

Layer 1 → Layer 2 → Layer 3 → Layer 4:
```
CLSTSpec (abstract relational)
  → CLSTModel (rate-aware, cs_staking)
    → CLSTRefinement (forward simulation via alpha)
      → extraction/CLSTModel.ml → 19 QCheck tests
```

### Non-obvious design decisions and obstacles

**I1 zero-supply floor is NOT a universal spec invariant.**
The initial `spec_wf` included `sp_supply = 0 → sp_staking = 0` (I1).  But
`spec_reward` increases `sp_staking` while `sp_supply` is unchanged — so I1 is
broken by reward on a zero-supply state.  I1 was removed from `spec_wf`
(4 conditions remain).  CLSTModel.wf_state likewise has no zero-supply-floor.

**Rocq conjunction patterns must be nested, not flat.**
In Rocq 9.x, `A /\ B /\ C /\ D` is right-associative:
`A /\ (B /\ (C /\ D))`.  The pattern `(H1 & H2 & H3 & H4)` works for 4
elements (syntactic sugar for nested pairs), but mixing named/wildcard slots
in a flat list can fail with "Expects a disjunctive pattern with 0 branches"
when the count is off by one.  Always verify the condition count and use
`refine (conj _ (conj _ ...))` for goals.

**Rocq stdlib lemma names differ from Coq 8.x.**
Several lemmas had to be renamed:
- `Z.div_nonneg` → `Z.div_pos` (Rocq)
- `Z.mul_nonneg` → `Z.mul_nonneg_nonneg` (Rocq)
- `nlinarith` → does not exist; use `assert ... by ring. lia.`
- `Z.mod_nonneg` → `Z.mod_pos_bound` (gives both bounds `0 <= r < b`)

**`deposit_rate_error_bound` required ring + lia + Z.div_mod pattern.**
The bound `|mint_tokens * L - S * delta| < L` involves integer floor division.
`ring` can't handle `Z.div`; `nlinarith` doesn't exist.  The working pattern:
1. `cbv zeta` to unfold `let` bindings in goal
2. `set q := delta * S / L` (opaque name)
3. `assert (Hdm : ...) by (apply Z.div_mod; lia)` (quotient-remainder identity)
4. `assert (Hbd : ...) by (apply Z.mod_pos_bound; lia)` (modular bounds)
5. `assert (Hsimp : ...) by ring` (polynomial identity, no division)
6. `lia` closes with all three auxiliary facts in context

**`injection Heq as -> ->` fails when first equation's LHS not in goal.**
In `spec_slash_wf`, proving `nonneg_ledger (slash_frozen ...)` requires:
`in_map_iff → destruct [[c w] [Heq Hinc]] → simpl in Heq`.
After `simpl`, `Heq : (c, slash_bucket w L p) = (k, v)`.
`injection Heq as -> ->` extracts `c = k` and tries to rewrite `c` in the
goal `0 <= v`; fails with "Found no subterm matching".
Fix: `injection Heq as _ <-.` — discard the key equation, rewrite backwards
with the value equation (`v` → `slash_bucket w L p`).

**Z.div extraction: must add `Extract Inlined Constant Z.div => "(/)"`.`**
CLSTModelExtraction.v must explicitly map `Z.div` to OCaml `(/)`.  Without
this, the extracted `mint_tokens` function contains an unresolved reference
that produces a verbose structured `Z.div_eucl` computation instead of a
single integer division.

### Metrics

| Metric | Value |
|--------|-------|
| 4-layer theory files | 4 |
| Lines of Rocq (4-layer core) | 939 |
| Lines of OCaml — extracted (auto-generated) | 465 |
| Lines of OCaml — QCheck PBT | 321 |
| Lines of OCaml — Alcotest conformance | 235 |
| Total Rocq defs/lemmas (4-layer) | 59 |
| Simulation lemmas (CLSTRefinement) | 7 |
| PBT tests | 19 |
| Total PBT cases | ~19000 |
| Conformance tests (passing) | 4 |
| Conformance tests (TODO stubs) | 3 |
| Admitted | 0 |
| Extra axioms | 0 |
| Proof obstacles | 5 (I1 removal, conjunction patterns, lemma renames, ring+lia pattern, injection direction) |

---

## 2026-04-07 — Phase 1: single-layer CLSTTypes architecture

### What was built

**Rocq theories** (5 files, ~1154 loc):

| File | Lines | Theorems | Admitted |
|------|-------|----------|---------|
| `CLSTTypes.v` | 338 | 13 | 0 |
| `CLSTProofs.v` | 427 | 23 | 0 |
| `CLSTFA2_1.v` | 144 | 11 | 0 |
| `CLSTConsistency.v` | 192 | 14 examples | 0 |
| `CLSTExtraction.v` | 53 | — | 0 |

**OCaml + dune** (3 hand-written files):
- `extraction/CLSTTypes.ml` (353 loc, auto-generated)
- `test/test_clst_model.ml` (264 loc, 14 QCheck tests)
- `test/integration/test_clst_conformance.ml` (276 loc, 7 Tezt tests)
- `extraction/dune`, `test/dune`

**All 14 PBT tests pass** (`random seed: 427913090`).
**All 7 conformance tests pass** (7/7 SUCCESS).

### Non-obvious design decisions and obstacles

**`cbv zeta` is the only tactic that reduces `let` bindings in hypotheses.**
`cbv iota beta` does NOT reduce `let f := expr` bindings.  When `do_transfer`
uses three `let` bindings (`from_bal`, `l1`, `to_bal`), the initial proof
attempt with `simpl` and `cbv iota beta` left unexpanded `let` terms in the
hypothesis, making `injection H as <-` produce goals with unmatched names.
The fix: add `cbv zeta in H` after `destruct` on the guard conditions, which
expands all `let` bindings at once before `injection`.

**`set` + `unfold` two-step for supply conservation.**
Using `set (l1 := ledger_set ...)` creates an opaque name for readability.
But `rewrite ledger_sum_set_update` requires the goal to contain
`ledger_sum (ledger_set ...)` literally.  After the first rewrite, `l1` in the
remaining goal is still opaque, so the second rewrite fails with "no subterm
matching".  Fix: `unfold l1` (full unfold, not `at n`) before the second
rewrite.

**Self-transfer makes `transfer_from_balance` false without `from_ ≠ to_`.**
For `from_ = to_`, `do_transfer` decrements then increments the same ledger
entry; the net effect is identity.  The theorem "balance decreases by `amount`"
is false in this case.  Added `from_ ≠ to_` precondition to
`transfer_from_balance`, `fa2_transfer_from_decreases`, and
`fa2_transfer_from_nonneg`.

**`eq_sym` direction in `ledger_get_set_other` side goals.**
`rewrite ledger_get_set_other` on `ledger_get (ledger_set l1 to_ ...) from_`
generates the side goal `to_ ≠ from_`.  After `intro H'`, `H' : to_ = from_`.
Closing requires `Hne (eq_sym H')` (flip `H'` before passing to `Hne : from_ ≠ to_`).
The second rewrite on `ledger_get (ledger_set s.cs_ledger from_ ...) to_`
generates `from_ ≠ to_`; after `intro H'`, `H' : from_ = to_`, so `Hne H'` directly.

**`reward_wf` / `slash_wf` needed `eqn:Hn` for `lia` to close.**
`destruct (reward <? 0); [discriminate|]` does not preserve the fact
`¬ (reward < 0)` in context.  Without it, `lia` cannot prove `0 ≤ reward`.
Fix: `destruct (reward <? 0) eqn:Hn; [discriminate|]. apply Z.ltb_ge in Hn.`

**`CLSTConsistency.v` `wf_s0` needed explicit `refine (conj _ ...)` structure.**
`repeat split` produced an unpredictable number of subgoals (some were closed
automatically), causing bullet structure to fail.  Replaced with
`refine (conj _ (conj _ (conj _ (conj _ (conj _ _)))))` for exactly 6 goals.

**`CLSTConsistency.v` expected values for examples with existing keys.**
Initial example expected values assumed `ledger_set` was prepend-only.  In
fact it removes existing entries for the key via `filter`, so:
- `ex_deposit_zero`: address 1 already in ledger → `[(1, 1000); (2, 500)]`
  not `[(1, 1000); (1, 1000); (2, 500)]`
- `ex_redeem_ok`: `[(1, 700); (2, 500)]` not `[(1, 700); (1, 1000); (2, 500)]`
- `ex_transfer_ok`: `[(2, 700); (1, 800)]` not `[(2, 700); (1, 800); (2, 500)]`
- `ex_transfer_self`: `[(1, 1000); (2, 500)]` (identity) not `[(1, 1000); (1, 800); ...]`

**`staking_state` extracts as plain `int`, not a record.**
The Rocq `staking_state` is a single-field record `{ss_staking : Z}`, which
Rocq's extraction collapses to `int` (singleton inductive → base type).
The QCheck test file initially used `{ ss_staking = ... }` record syntax;
fixed to use `int` directly.

**`List.fold_right` argument order in extracted OCaml.**
The Rocq `fold_right f init l` extraction maps to OCaml's
`List.fold_right f l init` (OCaml has `f, list, init` order).
The hand-written OCaml `ledger_sum_ocaml` used the wrong order; fixed.

**`ExtrOcamlBasic` eliminates need for shim modules.**
Unlike op_compare (which needed `Datatypes.ml`, `BinInt.ml`, `OpCmpTypes.ml`
shims), adding `From Stdlib Require Import ExtrOcamlBasic` causes the
extraction to produce `(int * int) list` for ledgers directly.  No shim
modules are needed.  This is the correct pattern when the model only uses
standard Rocq types (`Z`, `list`, `option`, `bool`, `prod`).

### Metrics

| Metric | Value |
|--------|-------|
| Theory files | 5 |
| Lines of Rocq (`wc -l theories/*.v`) | 1154 |
| Lines of OCaml — extracted (auto-generated) | 353 |
| Lines of OCaml — QCheck PBT | 264 |
| Lines of OCaml — integration conformance test | 276 |
| Top-level theorems (CLSTProofs) | 23 |
| Top-level theorems (CLSTFA2_1) | 11 |
| Helper lemmas (CLSTTypes) | 13 |
| Ground-term examples (CLSTConsistency) | 14 |
| PBT tests (QCheck) | 14 |
| Total PBT cases | ~14000 |
| Integration conformance tests (Tezt) | 7 |
| Admitted | 0 |
| Extra axioms | 0 |
| Shim modules needed | 0 (ExtrOcamlBasic sufficient) |
| Key proof obstacles | 5 (cbv zeta, set+unfold, self-transfer, eq_sym direction, eqn:Hn) |
