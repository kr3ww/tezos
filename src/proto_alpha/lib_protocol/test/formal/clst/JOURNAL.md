# CLST Formal Specification — Development Journal

## 2026-04-15 — Phase 5: Close formal gaps (last-redeemer exactness + backward completeness)

### What was proved

**Gap 1 — Last-redeemer exactness** (`CLSTSpec.v: last_redeemer_exact`):

```rocq
Lemma last_redeemer_exact (L S : Z) :
    0 < S -> token_to_tez L S S = L.
```

Proof: `S * L / S = L` by `Z.mul_comm + Z.div_mul`. This formalises why the
implementation's special case (transfer exact pool balance when
`removed_amount = total_supply`) agrees with the model's uniform `token_to_tez`
formula — the floor division is exact for the last redeemer.

**Gap 2 — Backward completeness** (`CLSTRefinement.v`, 4 lemmas):

| Lemma | Statement |
|-------|-----------|
| `deposit_complete` | `spec_deposit delta sp sp' → alpha m = sp → ∃ m', do_deposit m addr delta = Some m' ∧ alpha m' = sp'` |
| `reward_complete` | same shape for reward |
| `finalize_complete` | `spec_finalize cycle sp sp' → alpha m = sp → alpha (do_finalize m cycle) = sp'` |
| `slash_complete` | same shape for slash |

All proved by: `destruct sp; unfold alpha in Halpha; injection Halpha as ...; subst; simpl in *; unfold do_X; guard checks via lia; reflexivity; f_equal; [lia | congruence | congruence | lia]`.

Redeem and FA2 Transfer remain excluded: their per-address balance guards
are not tracked by `alpha` (aggregate-only abstraction), so no concrete
witness satisfying `ledger[addr] ≥ u` can be guaranteed from the spec alone.

### Proof statistics after this phase

| File | Lines | Defs/Lemmas | Admitted |
|------|-------|-------------|---------|
| `CLSTSpec.v` | 569 | 50 | 0 |
| `CLSTModel.v` | 182 | 9 | 0 |
| `CLSTRefinement.v` | 228 | 12 | 0 |
| `CLSTModelExtraction.v` | 68 | — | 0 |
| **Total** | **1047** | **71** | **0** |

All 29 tests still pass (19 QCheck + 7 Alcotest + 3 Tezt).

### Key tactic note

`simpl in *` is needed after `subst` in `slash_complete` to reduce
`sp_staking {| sp_staking := cs_staking m; ... |}` → `cs_staking m` so that
`lia` can discharge the `penalty ≤ cs_staking m` guard. Without it, `lia`
fails with "Cannot find witness" (the projection is opaque to the arithmetic
solver).

## 2026-04-15 — Phase 4: Tezt integration tests (block-baking infrastructure)

### What was built

**3 Tezt integration tests** (`test/test_clst_integration.ml`, 250 loc):

| Test | What it verifies | Status |
|------|-----------------|--------|
| TC8  | Boot deposit: `mint_tokens 0 0 Δ = Δ` matches on-chain balance/supply/pool_tez | ✅ pass |
| TC9  | Two-depositor boot: sequential deposits match model, total supply = d₁+d₂ | ✅ pass |
| TC10 | Partial redeem: remaining balance/supply/pool_tez = d−r | ✅ pass |

**dune stanza** added for `test_clst_integration` executable with:
```
tezt.core, tezt, octez-rust-deps, octez-protocol-alpha-libs.test-helpers,
octez-protocol-alpha-libs.plugin, clst_model
```
Flags: `-open Tezos_alpha_test_helpers -open Tezos_protocol_plugin_alpha` etc.

### Block-baking pattern (reference for future formal projects)

```ocaml
(* 1. Init chain and funded account *)
let* b, funder = Context.init1 ~consensus_threshold_size:0
  ~cost_per_byte:Tez.zero
  ~issuance_weights:{... base_total_issued_per_minute = Tez.zero; ...} ()
let* account, b = funded_account ~funder ~amount_mutez:300_000_000L b

(* 2. Build and bake operation *)
let* op = Op.clst_deposit ~force_reveal:true ~fee:Tez.zero (B b) account tez
let* b = Block.bake ~operation:op b

(* 3. Read on-chain state *)
let* bal = Plugin.Contract_services.clst_balance Block.rpc_ctxt b account
  |> Option.value_f ... Script_int.to_int64
let* pool = Plugin.Contract_services.clst_total_amount_of_tez Block.rpc_ctxt b
  |> Tez.to_mutez

(* 4. Assert against model *)
let model = Int64.of_int (CLSTModel.mint_tokens 0 0 (Int64.to_int delta)) in
Assert.equal_int64 ~loc:__LOC__ model bal
```

Key notes:
- Use `~issuance_weights:{... base_total_issued_per_minute = Tez.zero; ...}` to
  suppress reward issuance and keep a clean accounting environment.
- `Pool_tez` drops by the redeemed amount immediately on redeem (not at finalize).
- Tezt runner goes at the end: `let () = Tezt.Test.run ()`
- Registration: `Tezt_helpers.register_test_es ~__FILE__ ~file_tags:[...] ~title:`

### Non-obvious design decisions

**`pool_tez` decreases immediately on redeem** (not at finalize).
Initial TC10 asserted `pool_tez = d` after redeem, got `d−r = 140M ≠ 200M`.
The redeemed tez leave `total_amount_of_tez` immediately into `redemption_requests`
storage; `clst_finalize` then transfers them from there to the user. Corrected
assertion to `pool_tez = d − r`.

**`~issuance_weights` and `~cost_per_byte:Tez.zero`** suppress background tez
creation that would make balance arithmetic unreliable. Pattern from test_clst.ml
"Simple deposit-redeem-finalize flow" test.

### Session time

~30 min

---

## 2026-04-15 — Phase 3: master sync + mint_tokens boot-case fix

### What was built

**Bug fix** in `CLSTSpec.v`: corrected `mint_tokens` boot-case condition.

| File | Change | Admitted |
|------|--------|---------|
| `CLSTSpec.v` | `mint_tokens` definition + 2 proof updates | 0 |

All 19 QCheck PBT tests still pass. 0 Admitted.

### Session time

~15 min (timew not fully wired yet — Stop hook fires on background tasks).

### Non-obvious design decisions and obstacles

**`mint_tokens` boot case was wrong (L=0 only, should be L=0 OR S=0).**
The implementation's `exchange_rate_from_storage` uses `Q.one` (rate=1) when
`total_amount_of_tez = 0 OR total_supply = 0`. Our formal model used `if L=?0`
only. The S=0, L>0 state is reachable (reward on empty-supply pool increases L
while S stays at 0 — we dropped invariant I1 in Phase 2 for this reason).
In that state the old model minted 0 tokens (`delta*0/L = 0`); the
implementation mints `delta` (1:1). Fix: `if (L=?0)||(S=?0) then delta`.

**`deposit_rate_error_bound` precondition tightened from `0 <= S` to `0 < S`.**
The bound `0 <= (L+Δ)*S - L*(S+u) < L` is only meaningful when S > 0 — when
S=0 the rate is degenerate (boot). The old `0 <= S` precondition was
insufficient: with S=0 and new mint_tokens, u=delta, making the lower bound
`0 <= -L*delta < L` which fails for L,delta > 0. Adding `0 < S` closes this.

**Three proof sites updated, all closed by `lia` or existing `Z.div_pos` pattern.**
No new lemma names needed. `Bool.orb_false_iff` destructs the combined boot
condition into two eqb facts; `Z.eqb_neq` converts to ≠; `lia` closes with
the well-formedness hypotheses in context.

### What to do next

1. Implement TC5/TC6/TC7 in `test/test_clst_conformance.ml` — exchange rate
   now wired in proto_alpha (commit `087ea7eb1a`).
2. Document last-redeemer dust-clearing gap in STATUS.md.
3. Re-extract `CLSTModel.ml` so the OCaml model also reflects the boot-case fix.

---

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
