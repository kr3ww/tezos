# Validation Formal Specification — Methodology

## Goal

Provide machine-checked assurance that the operation validation model of
`validate.ml` / `apply.ml` is sound: for every op kind, if validation accepts
an operation then apply also accepts it.  Per-kind postconditions for validation
success are also characterised (fee deducted, counter incremented, gas consumed,
attesting power accumulated, vote tally updated, nonce tip credited, slashing).

The model covers all nine operation kinds: attestation, proposals, ballot, nonce
revelation, activation, double evidence, transaction, delegation, origination.

## Assurance chain

```
validate.mli / apply.mli
  (spec source: interface contracts — all 9 operation kinds)
        ↓
ValidationTypes.v
  (abstract model: address = Z, 9-constructor op_kind,
   context (8-field) + conflict_state (8-field) split architecture)
        ↓
ValidationProofs.v
  (single-op: validate_apply_step_agree — proved for all 10 branches)
  (sequence: soundness — proved via apply_op_ctx_cond + validate_all_ctx_lift)
        ↓
ValidationSemantics.v
  (semantic characterisation: conflict_iff × 7, accounting × 8+)
        ↓
ValidationConsistency.v
  (ground-term examples for all 9 op kinds + Print Assumptions: zero axioms)
        ↓
ValidationExtraction.v
  (Rocq → OCaml)
        ↓
extraction/BinInt.ml + ValidationTypes.{ml,mli}
  (OCaml shim library: validation_model)
        ↓
test/test_validation_model.ml
  (QCheck PBT: 16 properties, ~16 000 iterations)
        ↓
test/integration/test_validation_conformance.ml
  (protocol conformance: C1–C15)
```

## Architecture: 5 layers

### Layer 1 — Types and single-operation model (ValidationTypes.v)

#### context / conflict_state split

The model mirrors the real protocol architecture where `validate.ml` and
`apply.ml` operate on different state:

```
context (persistent blockchain state — 8 fields):
  balances        : list (Z*Z)   (* address → mutez balance *)
  counters        : list (Z*Z)   (* address → counter *)
  attesting_power : Z            (* total attestation power this block *)
  vote_yay        : Z            (* ballot yay tally *)
  vote_nay        : Z            (* ballot nay tally *)
  vote_pass       : Z            (* ballot pass tally *)
  allocated       : list Z       (* set of allocated contract addresses *)
  delegates       : list (Z*Z)   (* address → delegate address *)

conflict_state (per-block transient — 8 fields):
  consensus_seen  : list (Z*Z)  (* (slot, round) pairs seen this block *)
  proposals_seen  : list Z      (* proposal delegate addresses *)
  ballots_seen    : list Z      (* ballot delegate addresses *)
  nonces_seen     : list Z      (* nonce levels *)
  activation_seen : list Z      (* activation account addresses *)
  denounced_seen  : list Z      (* double-evidence accused addresses *)
  manager_seen    : list Z      (* manager source addresses *)
  block_gas       : Z           (* remaining gas budget *)
```

`validate_op ctx cs op : vres conflict_state` reads `ctx` immutably for
precondition checks and reads/writes `cs` for conflict detection.

`apply_op ctx op : option context` reads/writes `ctx`; never touches `cs`.

#### Boolean-flag preconditions

Per-operation validity predicates (`sig_ok`, `period_ok`, `window_ok`, `hash_ok`)
are encoded as boolean arguments rather than concrete functions.  This keeps the
model parametric: `validate_op` is total and does not depend on concrete signature
schemes, voting-period tables, or nonce-hash functions.  The conformance tests
(C12–C15) verify that the corresponding protocol checks fire as expected.

#### State transitions on success

Each op kind performs real transitions:
- **OpAttestation**: add `(slot,round)` to `consensus_seen`; add `power` to `attesting_power`
- **OpProposals**: add `delegate` to `proposals_seen`
- **OpBallot**: add `delegate` to `ballots_seen`; add `(yay,nay,pass)` to vote tallies
- **OpNonceRevelation**: add `level` to `nonces_seen`; credit `tip` to `balances[revealer]`
- **OpActivation**: add `account` to `activation_seen`; credit `amount` to `balances[account]`
- **OpDoubleEvidence**: add `accused` to `denounced_seen`; slash `balances[accused]` by
  `Z.max 0 (balance − slash)`; credit `slash` to `balances[accuser]`
- **OpTransaction / OpDelegation / OpOrigination**: add `src` to `manager_seen`;
  deduct `fee` from `balances[src]`; increment `counters[src]`; consume `gas_limit` from
  `block_gas`; transfer `amount` for transaction; add `new_contract` to `allocated` for
  origination

### Layer 2 — Soundness proof (ValidationProofs.v)

**Key lemma** (proved): `validate_apply_step_agree` proves that for every op kind,
if `validate_op ctx cs op = inr cs'` then `∃ ctx', apply_op ctx op = Some ctx'`.
Proved for all 10 branches (9 op kinds + OpNoop) by:

- Non-manager ops (attestation, proposals, ballot, nonce, activation, evidence, noop):
  `apply_op` is total — `cbn [apply_op]; eexists; reflexivity` closes immediately
- Manager ops (transaction, delegation, origination):
  1. `cbn [validate_op] in H` — unfold validate_op in H (controlled delta, no Z.eqb normalisation)
  2. `destruct (gate) eqn:He; [discriminate|]` for each precondition gate
  3. `cbn [apply_op]; rewrite Ha, Hc, Hb (etc.); eexists; reflexivity`

**Corollary** (proved): `soundness_step` — the first op of a co_valid list applies.

**Keystone lemma** (proved): `apply_op_ctx_cond` — after `apply_op ctx op = Some ctx1`,
four monotonicity/freshness conditions hold between `ctx` and `ctx1`:
1. **Allocated monotone**: `In a ctx.(allocated) → In a ctx1.(allocated)`
2. **Counters preserved for non-manager-seen**: `~ In a cs.(manager_seen) → counters[a] unchanged`
3. **Balances non-decreasing for non-manager-seen**: `~ In a cs.(manager_seen) → balances[a] ≥ old`
4. **Freshness preserved**: `~ In a cs.(origination_seen) → ~ In a cs.(activation_seen) → ~ In a ctx.(allocated) → ~ In a ctx1.(allocated)`

Proved for all 10 op-kind branches using `validate_op_X_ok` lemmas (which extract
passed guards and the resulting `cs'` form), `cbn [field]` for record projection
without unfolding `update_z`, and careful inequality direction in `lookup_z_update_neq`.

**Lifting lemma** (proved): `validate_all_ctx_lift` — if `validate_all ctx cs ops = inr cs'`
and `apply_op_ctx_cond` holds between `ctx` and `ctx1`, then `validate_all ctx1 cs ops = inr cs'`.
Follows from induction using the 4 conditions to show each op's validate_op gates still pass.

**Sequence soundness** (proved): `soundness` (`co_valid ctx cs ops → safe_to_apply ctx ops`)
proved by induction on `ops`: peel off the head op, apply it to get `ctx1`,
use `validate_all_ctx_lift` + `apply_op_ctx_cond` to lift validate_all to `ctx1`,
then apply the IH at `ctx1`.

### Layer 3 — Semantic characterisation (ValidationSemantics.v)

**Conflict-iff theorems** (7 keyed op kinds):
Each theorem characterises the exact condition under which `validate_op` returns
a conflict error, in terms of the corresponding `seen` field.  The proof strategy:

- *Forward* (conflict → membership): the match arm returns `inl conflict`, so
  `existsb` returned true, which by the relevant eqb-iff lemma gives membership
- *Backward* (membership → conflict): if key is in the seen set, then `existsb`
  returns true (by eqb-iff), so the match arm fires; the remaining boolean gates
  (`negb sig_ok`, etc.) cannot re-route because the conflict guard is checked first

**Accounting theorems** (per op kind that has accounting):
Each theorem extracts a specific postcondition from the success case, using the
relevant `validate_op_X_ok` helper lemma to destructure the conjunction.  The
bracket-counting rule: a conjunction of n goals requires `[_ [_ ... [_ [Hp _]]]]]`
with n matching brackets.

### Layer 4 — Consistency (ValidationConsistency.v)

Ground-term examples for every op kind, verified by `reflexivity`:
- At least one success case and one conflict-error case per op kind
- Manager ops use a pre-allocated world (`w_mgr`, `w_two`) that satisfies
  the allocation check
- `ex_two_managers_seq` chains two manager ops and verifies the exact final
  balances after sequential fee deduction

`Print Assumptions` on all theorems: "Closed under the global context" (zero
axioms, no abstract parameters).

### Layer 5 — Extraction + QCheck (extraction/ + test/)

The extracted OCaml is compiled against the `BinInt.ml` shim (provides
`vres_result`, `module Z`, `existsb`) and the empty `Datatypes.ml` shim (for
`open Datatypes` emitted by Rocq 9 extraction with `ExtrOcamlBasic`).

QCheck exercises ~16 000 randomly generated inputs against 16 proved properties:
- 1 soundness + 1 non-vacuous soundness
- 7 conflict-detection properties (one per keyed op kind)
- 1 prefix soundness
- 6 accounting properties (fee, counter, gas ×2, power, tip)

Manager accounting PBTs use pre-allocated worlds so the allocation check is
satisfied and the accounting postconditions can be observed.

### Layer 6 — Integration conformance (test_validation_conformance.ml)

C1–C15 link the model to the running protocol.  See STATUS.md for the full table.

## Trust base

Trusted: Rocq kernel, OCaml type system, protocol test harness.

```
Print Assumptions validate_apply_step_agree. (* Closed under the global context *)
Print Assumptions soundness_step.            (* Closed under the global context *)
Print Assumptions soundness.                 (* Closed under the global context *)
Print Assumptions soundness_prefix.          (* Closed under the global context *)
```

Zero axioms. Zero `Admitted`. All 9 theorems in `Print Assumptions` blocks report
"Closed under the global context".

## Known gaps

**Typed addresses** — the model uses `Z` (integers) as keys; the protocol uses
typed keys (`Slot.t`, `Public_key_hash.t`, `Raw_level.t`, etc.).  Conformance
tests (C1–C15) cover structural properties without encoding keys numerically.

**Content semantics** — transaction/origination/delegation *content* post-conditions
(contract code execution, storage, originated contract state) are not modelled;
only fee-payment and conflict-detection layers are covered.

**Arbitrary-subset soundness** — `soundness_prefix` proves the prefix case; full
permutation soundness (any subset) would require a commutativity theorem and is
left as future work.

## Key proof engineering lessons

1. **`cbn [f]` vs `unfold f` in Rocq 9**: `unfold` and `simpl` normalise `Z.eqb`
   to `Zeq_bool` in hypotheses, while leaving `Z.eqb` in the goal, breaking
   `rewrite`-based proofs.  `cbn [validate_op]` performs controlled delta-reduction
   on only the named function — the essential technique for `validate_apply_step_agree`.

2. **`destruct gate; [discriminate|]` without `eqn:`**: once `cbn [validate_op] in H`
   has unfolded the function, `destruct` on a boolean gate eliminates the failure
   branch from H simultaneously with the goal.  No `rewrite` step needed.

3. **`change ... with ...` for safe fixpoint unfolding**: `change (validate_all w
   (op :: rest)) with (match validate_op w op with ...)` is a definitional equality
   check — it never evaluates further than the pattern and avoids `simpl` side-effects.

4. **Triple let for 3-tuples**: Rocq does not support `let (a, b, c) := expr` for
   3-tuples.  Use three separate `let` bindings.

5. **Bracket counting**: a proof obligation with n conjuncts after `destruct H as Hp`
   uses the pattern `[_ [_ ... [_ [Hp _]]]]` with exactly n opening brackets.

6. **`Z.max` for slashing floor**: `Z.max 0 (balance − slash)` prevents negative
   balances in the double-evidence accounting.  Requires `Extract Constant Z.max =>
   "max"` in the extraction file and `let max x y = max x y` in `BinInt.ml`.

7. **Allocation check for origination**: `in_listb new_contract allocated` must be
   `false` (new address not yet allocated) for `OpOrigination` to succeed.  PBTs
   use `new_contract` addresses outside the [0, 10] domain of random sources to
   ensure this check passes.

8. **Pre-allocated worlds for manager PBTs**: `empty_world` has empty `allocated`
   and `balances`, so all manager ops fail.  Manager accounting PBTs construct
   `{ empty_world with allocated = [src]; balances = [(src, bal)]; ... }` explicitly.
