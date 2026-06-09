# Validation Formal Specification — File Map

## Dependency graph

```
ValidationTypes.v
  ↑
ValidationProofs.v
ValidationSemantics.v  ──────────────────── ValidationExtraction.v
ValidationConsistency.v                               ↓
                                       extraction/ValidationTypes.ml
                                                      ↓
                              test/test_validation_model.ml (QCheck, 16 tests)
                         test/integration/test_validation_conformance.ml (C1–C15)
```

Superseded (retained for reference, not in `_CoqProject`; moved out of
`theories/` to `history/superseded/` during the 2026-06-09 apparatus
retrofit so that mechanical hygiene greps over `theories/` see only the
certified surface — the superseded files no longer compile and
`ValidationAnonymousOp.v` carries the pre-V19 `Parameter`/`Axiom`
declarations eliminated from the live model):
- `history/superseded/Validation{ManagerOp,VotingOp,AnonymousOp}.v`

## Build commands

```bash
# Compile all Rocq theories (from validation/)
opam exec --switch rocq -- make

# Run QCheck PBT (16 tests)
opam exec -- dune exec src/proto_alpha/lib_protocol/test/formal/validation/test/test_validation_model.exe

# Run integration conformance tests (C1–C15)
opam exec -- dune exec src/proto_alpha/lib_protocol/test/integration/main.exe -- \
  --file test_validation_conformance.ml
```

## Rocq theories (`theories/`)

### ValidationTypes.v
Core types and single-operation functions for all 9 operation kinds.

**Types**
- `address = Z` — operation key / source address
- `op_kind` — 9 constructors (plus OpNoop):
  - `OpAttestation (slot round power : Z) (sig_ok : bool)`
  - `OpProposals (delegate power : Z) (period_ok sig_ok : bool)`
  - `OpBallot (delegate yay nay pass : Z) (period_ok sig_ok : bool)`
  - `OpNonceRevelation (level tip revealer : Z) (window_ok hash_ok sig_ok : bool)`
  - `OpActivation (account amount : Z)`
  - `OpDoubleEvidence (accused accuser slash reward : Z) (valid : bool)`
  - `OpTransaction (src dst amount fee gas_limit ctr : Z) (sig_ok : bool)`
  - `OpDelegation (src new_delegate fee gas_limit ctr : Z) (sig_ok : bool)`
  - `OpOrigination (src new_contract init_balance fee gas_limit ctr : Z) (sig_ok : bool)`
  - `OpNoop`
- `context` — 8-field record (persistent blockchain state):
  - `balances`, `counters`, `attesting_power`, `vote_yay`, `vote_nay`, `vote_pass`,
    `allocated`, `delegates`
- `conflict_state` — 8-field record (per-block transient):
  - `consensus_seen`, `proposals_seen`, `ballots_seen`, `nonces_seen`,
    `activation_seen`, `denounced_seen`, `manager_seen`, `block_gas`
- `validate_error` — 24 constructors
- `vres A = sum validate_error A`

**Functions**
- `lookup_z : (Z*Z) list -> Z -> Z` — association-list lookup (0 default)
- `update_z : (Z*Z) list -> Z -> Z -> (Z*Z) list` — association-list update
- `in_listb : Z -> Z list -> bool` — membership test
- `slotround_eqb : (Z*Z) -> (Z*Z) -> bool` — pair equality
- `validate_op ctx cs op : vres conflict_state` — reads ctx, reads/writes cs
- `apply_op ctx op : option context` — reads/writes ctx, never touches cs
- `validate_all / apply_all` — fold over lists
- `co_valid / safe_to_apply` — list-level predicates

**Helper lemmas** (per op kind)
- `validate_op_X_ok` (9 op kinds) — disjointness + field equations on success
- `existsb_*_true/false` — membership ↔ existsb for three key types

### ValidationProofs.v
Single-op soundness proof, context-lifting machinery, and sequence soundness.

- `validate_apply_step_agree` — 10-branch proof (9 op kinds + OpNoop):
  non-manager ops: `cbn [apply_op]; eexists; reflexivity` (apply_op is total);
  manager ops: `cbn [validate_op] in H`, destruct each gate with `eqn:`,
  `cbn [apply_op]`, rewrite captured eqns, `eexists; reflexivity`
- `validate_all_cons_inr` — helper: if cons list validates, head op validates
- `soundness_step` — first op of a co_valid list is safe to apply (proved)
- `validate_all_prefix` — prefix of validating concat validates (proved)
- `validate_all_split` — both halves of a validated concat validate (proved)
- `apply_op_ctx_cond` — 4 monotonicity/freshness conditions after `apply_op ctx op = Some ctx1`:
  allocated monotone; counters/balances preserved for non-manager-seen; freshness preserved
- `ctx_conds_cs_mono` — if 4 conditions hold for `(ctx,cs)` and cs ⊆ cs', still hold for `(ctx,cs')`
- `validate_all_ctx_lift` — validate_all lifts across evolved ctx given 4 conditions
- `soundness` — `co_valid ctx cs ops → safe_to_apply ctx ops` (proved)
- `soundness_prefix` — prefix of co-valid is safe to apply (proved)

**Key proof technique**: `cbn [validate_op] in H` / `cbn [apply_op]` (controlled
delta-reduction; avoids `Z.eqb → Zeq_bool` normalisation from `unfold`).
For manager ops, `destruct (expr) eqn:He; [discriminate|]` captures each boolean
gate in a named hypothesis for later `rewrite` into the apply_op goal.
For `apply_op_ctx_cond`: use `validate_op_X_ok` lemmas; `cbn [field]` not `simpl`;
keep `Hnc : ~ In` before destruct-eqn; assert boolean form of Hb without pre-converting.

### ValidationSemantics.v
Semantic characterisation theorems for all 9 op kinds.

**Conflict iff** (7 keyed op kinds):
- `validate_op_attestation_conflict_iff` — ConsensusConflict ↔ (slot,round) ∈ consensus_seen
- `validate_op_proposals_conflict_iff` — ProposalsConflict ↔ delegate ∈ proposals_seen
- `validate_op_ballot_conflict_iff` — BallotConflict ↔ delegate ∈ ballots_seen
- `validate_op_nonce_conflict_iff` — NonceConflict ↔ level ∈ nonces_seen
- `validate_op_activation_conflict_iff` — ActivationConflict ↔ account ∈ activation_seen
- `validate_op_evidence_conflict_iff` — EvidenceConflict ↔ accused ∈ denounced_seen
- `validate_op_transaction_conflict_iff` — ManagerConflict ↔ src ∈ manager_seen
  (shared by OpDelegation and OpOrigination too)

**Accounting theorems**:
- `validate_op_delegation_fee` — on success, balances[src] = old − fee
- `validate_op_delegation_counter` — on success, counters[src] = old + 1
- `validate_op_delegation_gas` — on success, block_gas = old − gas_limit
- `validate_op_transaction_gas` — on success, block_gas = old − gas_limit
- `validate_op_attestation_power` — on success, attesting_power = old + power
- `validate_op_ballot_tally` — on success, vote_yay/nay/pass updated by (yay, nay, pass)
- `validate_op_nonce_tip` — on success, balances[revealer] = old + tip
- `validate_op_evidence_accounting` — on success, accused balance reduced (Z.max 0 (bal−slash))

**Structural**:
- `validate_all_nil`, `apply_all_nil`, `co_valid_nil`, `safe_to_apply_nil`
- `validate_all_suffix_ok` — suffix of validating concat validates from intermediate state

### ValidationConsistency.v
Inhabited witnesses + ground-term examples + Print Assumptions audit.

- `empty_context` / `empty_cs` — all-zero/empty context and conflict_state
- `w_mgr` — context with one allocated account (addr=1, bal=100, ctr=0)
- `w_two` — context with two allocated accounts for multi-op sequencing
- Ground-term examples for all 9 op kinds (success + at least one failure case each)
- `ex_two_managers_seq` — chains OpTransaction + OpDelegation; checks exact balances
- `Print Assumptions` on all key theorems — "Closed under the global context"

### ValidationExtraction.v
Extraction directives to OCaml.

- `Z` / `positive` / `N` / `nat` → `int`
- `Z.add/sub/mul/opp/eqb/ltb/leb/compare/succ/pred/max` → OCaml arithmetic
- `negb/andb/orb` → `not/(&&)/(||)`
- `List.fold_right` → argument-order swap
- `sum` → `vres_result` with constructors `VErr` / `VOk`

## Extraction shim (`extraction/`)

### BinInt.ml (hand-written)
Provides `open BinInt` environment expected by extracted code:
- `type ('a,'b) vres_result = VErr of 'a | VOk of 'b`
- `module Z` with `eqb`, `leb`, `ltb`, `sub`, `add`, `max`
- `existsb = List.exists`

### Datatypes.ml (hand-written)
Empty shim for `open Datatypes` emitted by Rocq 9 extraction with `ExtrOcamlBasic`.

### ValidationTypes.ml / ValidationTypes.mli (auto-generated)
Generated by `opam exec --switch rocq -- make`.  Do not edit.
Exposes `context` (8-field) and `conflict_state` (8-field) records,
24-constructor `validate_error`, 9+1-constructor `op_kind`, and all functions/helpers.

### dune
Two libraries:
- `validation_shims` — `BinInt`, `Datatypes`
- `validation_model` — `ValidationTypes`, depends on `validation_shims`

## QCheck PBT (`test/`)

### test_validation_model.ml
Standalone (no protocol runtime), 16 tests:
- PBT1 soundness (2000 iterations)
- PBT1b soundness non-vacuous via `make_co_valid` (500 iterations)
- PBT2 attestation conflict — ConsensusConflict (1000 iterations)
- PBT3 proposals conflict — ProposalsConflict (1000 iterations)
- PBT4 ballot conflict — BallotConflict (1000 iterations)
- PBT5 nonce conflict — NonceConflict (1000 iterations)
- PBT6 activation conflict — ActivationConflict (1000 iterations)
- PBT7 evidence conflict — EvidenceConflict (1000 iterations)
- PBT8 transaction conflict — ManagerConflict (1000 iterations)
- PBT9 prefix soundness (1000 iterations)
- PBT10 delegation fee deducted (2000 iterations)
- PBT11 delegation counter incremented (2000 iterations)
- PBT12 delegation gas consumed (2000 iterations)
- PBT13 transaction gas consumed (2000 iterations)
- PBT14 attestation power accumulated (2000 iterations)
- PBT15 nonce tip credited (2000 iterations)

## Integration conformance tests (`test/integration/`)

### test_validation_conformance.ml
C1–C15 link the model to the running protocol (see STATUS.md for full table).

## Key design decisions

1. **`address = Z`** — protocol uses typed keys (`Slot.t`, `Public_key_hash.t`, etc.);
   for the model, any linear order suffices; `Z` provides `Z.eqb` directly.

2. **Boolean flags for preconditions** — `sig_ok`, `period_ok`, `window_ok`, `hash_ok`
   encode per-operation validity predicates as boolean arguments.  This keeps the model
   parametric: `validate_op` is total and does not depend on concrete signature schemes
   or period tables.

3. **ctx/cs split** — `context` (8-field, persistent) and `conflict_state` (8-field,
   per-block transient) mirror the real protocol architecture.  `validate_op` reads
   ctx immutably and threads cs; `apply_op` reads/writes ctx and never touches cs.
   `validate_apply_step_agree` is a genuine cross-function agreement proof.

4. **`Z.max 0 (balance − slash)` for slashing** — double-evidence slashing cannot
   produce negative balances; the `Z.max` guard models the protocol's floor at zero.
   Requires `Extract Constant Z.max => "max"` in extraction.

5. **Allocation check for origination** — `OpOrigination` checks that the new contract
   address (`new_contract`) is not already in `allocated`; on success it adds it.  This
   models the protocol's contract-uniqueness invariant.

6. **`vres` instead of `result`** — Rocq's `sum` extracts to OCaml's `result` with
   constructor order mismatch (`inl → Error`, `inr → Ok`).  A custom `vres_result`
   avoids this.

7. **No `simpl` on validate_op internals** — `simpl` / `unfold` normalise `Z.eqb` to
   `Zeq_bool` in Rocq 9, breaking `rewrite`-based proofs.  `cbn [validate_op]` is
   used instead.
