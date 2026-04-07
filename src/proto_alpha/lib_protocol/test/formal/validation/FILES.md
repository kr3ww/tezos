# Validation Formal Specification — File Map

## Dependency graph

```
ValidationTypes.v
  ↑
ValidationProofs.v
ValidationSemantics.v
ValidationManagerOp.v ─────────────────────── ValidationExtraction.v
ValidationVotingOp.v                                     ↓
ValidationAnonymousOp.v                    extraction/ValidationTypes.ml
  ↑                                                       ↓
ValidationConsistency.v          test/test_validation_model.ml (QCheck, 6 tests)
                            test/integration/test_validation_conformance.ml (C1–C15)
```

## Build commands

```bash
# Compile all Rocq theories (from validation/)
opam exec --switch rocq -- make

# Run QCheck PBT (6 tests)
opam exec -- dune exec src/proto_alpha/lib_protocol/test/formal/validation/test/test_validation_model.exe

# Run integration conformance tests (C1–C15)
opam exec -- dune exec src/proto_alpha/lib_protocol/test/integration/main.exe -- \
  --file test_validation_conformance.ml
```

## Rocq theories (`theories/`)

### ValidationTypes.v
Core types and single-operation functions.

**Types**
- `address = Z` — operation key / manager source address
- `op_kind` — five validation passes: `OpConsensus key | OpVoting key | OpAnonymous key | OpManager src | OpNoop`
- `conflict_state` — four-field record `{ consensus_seen; voting_seen; anonymous_seen; manager_seen }`
- `apply_state` — four-field record `{ applied_consensus; applied_voting; applied_anonymous; applied_managers }`
- `validate_error` — `ConsensusConflict key | VotingConflict key | AnonymousConflict key | ManagerConflict src`
- `vres A = sum validate_error A`

**Functions**
- `validate_op cs op : vres conflict_state` — check op against its pass's seen list
- `apply_op st op : option apply_state` — apply op; fails if key/source already applied
- `validate_all cs ops : vres conflict_state` — fold validate_op over list
- `apply_all st ops : option apply_state` — fold apply_op over list
- `extract_consensus/voting/anonymous/managers ops` — extract keys per pass

**Predicates**
- `co_valid ops` — exists cs, validate_all empty_cs ops = inr cs
- `safe_to_apply ops` — exists st, apply_all empty_as ops = Some st

**Helper lemmas** (one set per pass + consensus/voting/anonymous)
- `existsb_zeqb_true/false` — membership ↔ existsb (Z.eqb)
- `validate_op_X_ok` (X = consensus, voting, anonymous, manager) — success gives disjointness + extension
- `apply_op_X_ok` — success gives disjointness + field equations

### ValidationProofs.v
Main soundness proof.

- `validate_all_consensus_ok` — validate success → NoDup consensus keys ∧ disjoint from seen
- `validate_all_voting_ok` — validate success → NoDup voting keys ∧ disjoint from seen
- `validate_all_anonymous_ok` — validate success → NoDup anonymous keys ∧ disjoint from seen
- `validate_all_managers_ok` — validate success → NoDup manager sources ∧ disjoint from seen
- `apply_all_nodups_ok` — NoDup + disjoint for all 4 passes → apply succeeds
- `soundness` — `co_valid ops → safe_to_apply ops`
- `validate_all_prefix_ok` — prefix of validating concat validates
- `soundness_prefix` — prefix of co-valid is safe to apply

**Key proof technique**: avoids `simpl` which normalises `Z.eqb` to `Zeq_bool`; uses
`cbn [validate_all]` + `rewrite Hop` on `validate_op` result.  Each `validate_all_X_ok`
lemma handles 5 op cases; the "own pass" case builds `NoDup`; "other pass" cases
transfer field equalities from `validate_op_X_ok`.

### ValidationSemantics.v
Semantic characterisation theorems.

- `validate_op_X_conflict_iff` (4×) — conflict iff key already in X_seen
- `validate_op_noop_ok` — OpNoop always validates
- `validate_op_X_extends` (4×) — success extends X_seen by prepending key
- `apply_op_X_conflict_iff` (4×) — apply fails iff key already in applied_X
- `apply_op_noop_ok` — OpNoop always applies
- `validate_all_nil`, `apply_all_nil`, `co_valid_nil`, `safe_to_apply_nil`
- `validate_all_suffix_ok` — suffix of validating concat validates from intermediate state

### ValidationManagerOp.v
Fee-payment soundness for manager operations.

**New types**
- `manager_account` — `{ ma_counter : Z; ma_balance : Z }` (mutez)
- `block_gas` — `{ bg_remaining : Z }` (gas units remaining in block)
- `manager_op` — `{ mo_src; mo_counter; mo_fee; mo_gas_limit }` (fee-payment fields)
- `wf_account`, `wf_gas` — well-formedness predicates (non-negativity)

**Precondition**
- `validate_manager_pre acc op gas` — the three checks validate.ml performs:
  counter correctness (`op.counter = acc.counter + 1`),
  balance sufficiency (`0 ≤ fee ≤ balance`),
  gas announcement (`0 ≤ gas_limit ≤ gas_remaining`)

**Functions (total)**
- `apply_manager_fee acc op` — deducts fee, increments counter; never fails
- `consume_gas gas op` — subtracts gas_limit from block budget; never fails
- `apply_manager_fees acc gas ops` — batch: threads state through a list

**Theorems**
- `validate_manager_fee_ok` — single-op: precondition → wf after fee payment
- `validate_manager_batch_fee_ok` — batch: sequential precondition → all wf
- `apply_manager_fees_counter` — after n ops, counter = initial + n
- `validate_op_and_fee_ok` — conflict check + precondition → wf fee + seen updated

**Relationship to conflict model**: imports `ValidationTypes`; shares only the
source address (`mo_src` = conflict key).  The conflict check and the fee-payment
check are proved separately and combined in `validate_op_and_fee_ok`.

### ValidationVotingOp.v
Voting-operation precondition soundness.

**Types**
- `period_kind` — `Proposal | Exploration | Cooldown | Promotion | Adoption`
- `voting_op` — `VotingProposals | VotingBallot`
- `voting_tally` — `{ proposal_rolls : Z; ballot_rolls : Z }`
- `wf_tally` — both counts non-negative

**Precondition**
- `validate_voting_pre period power op` — two checks:
  power > 0 (delegate has positive rolls), period matches op kind
  (Proposals→Proposal, Ballot→Exploration∨Promotion)

**Function (total)**
- `apply_voting_op power t op` — adds `power` to the appropriate tally; never fails

**Theorems**
- `validate_voting_ok` — precondition → wf tally + tally increased by exactly `power`
- `validate_voting_batch_ok` — batch: sequential preconditions → all tallies wf
- `apply_voting_batch_monotone` — batch: both tallies are non-decreasing
- `validate_op_and_voting_ok` — conflict check + voting precondition → wf tally + voting_seen updated

**Zero axioms** — all theorems closed under the global context.

### ValidationAnonymousOp.v
Nonce-revelation precondition soundness.

**Declared parameters** (abstract; concrete in protocol)
- `nonce_to_hash : nonce -> nonce_hash` — hash function
- `revelation_tip : Z` — tip paid to revealer (positive by `revelation_tip_pos`)

**Types**
- `revelation_window` — `{ window_open : cycle; window_close : cycle }`
- `seed_entry` — `{ committed_hash : nonce_hash; already_revealed : bool }`
- `revealer_account` — `{ rev_balance : Z }`
- `wf_rev_account` — balance non-negative

**Precondition**
- `validate_anonymous_pre w entry n_cycle n` — three checks:
  cycle in window (`window_open ≤ n_cycle < window_close`),
  nonce matches committed hash, not already revealed

**Functions (total)**
- `apply_revelation acc` — credits `revelation_tip` to `rev_balance`; never fails
- `mark_revealed entry` — marks seed entry as revealed

**Theorems**
- `validate_anonymous_ok` — precondition → wf account + balance += tip + entry marked
- `validate_anonymous_batch_ok` — batch: all preconditions → final account wf
- `apply_revelations_monotone` — batch: balance never decreases
- `validate_op_and_revelation_ok` — conflict check + revelation precondition → wf balance + anonymous_seen updated

**Three abstract parameters** — `nonce_to_hash`, `revelation_tip`, `revelation_tip_pos`.

### ValidationConsistency.v
Inhabited witness + ground-term examples + Print Assumptions audit.

- `spec_is_inhabited` — proves `co_valid []` (non-vacuous)
- 13 ground examples checked by `reflexivity` (covering all 4 passes)
- `Print Assumptions` on 7 key theorems — all "Closed under the global context"

### ValidationExtraction.v
Extraction directives to OCaml.

- `Z` / `positive` / `N` / `nat` → `int`
- `Z.add/sub/mul/opp/eqb/ltb/leb/compare/succ/pred` → OCaml arithmetic
- `negb/andb/orb` → `not/(&&)/(||)`
- `List.fold_right` → argument-order swap
- `sum` → `vres_result` with constructors `VErr` / `VOk`

## Extraction shim (`extraction/`)

### BinInt.ml (hand-written)
Provides `open BinInt` environment expected by extracted code:
- `type ('a,'b) vres_result = VErr of 'a | VOk of 'b`
- `module Z` with `eqb : int -> int -> bool`
- `existsb = List.exists`

### ValidationTypes.ml / ValidationTypes.mli (auto-generated)
Generated by `opam exec --switch rocq -- make`.  Do not edit.
Now exposes 4-field `conflict_state` and `apply_state` records,
4-constructor `validate_error`, and 5-constructor `op_kind`.

### dune
Two libraries:
- `validation_shims` — `BinInt` only
- `validation_model` — `ValidationTypes`, depends on `validation_shims`

## QCheck PBT (`test/`)

### test_validation_model.ml
Standalone (no protocol runtime):
- PBT1 soundness (2000 iterations)
- PBT2 consensus conflict (1000 iterations)
- PBT3 voting conflict (1000 iterations)
- PBT4 anonymous conflict (1000 iterations)
- PBT5 manager conflict (1000 iterations)
- PBT6 prefix soundness (1000 iterations)

## Integration conformance test

### test/integration/test_validation_conformance.ml
- C1: distinct manager sources — both validate successfully
- C2: same manager source — second op fails with `Manager_restriction`
- C3: prefix soundness — prefix of co-valid list validates
- C4: duplicate consensus key — second attestation fails with `Conflicting_consensus_operation`
- C5: duplicate voting key — second proposals fails with `Conflicting_proposals`
- C6: duplicate anonymous key — duplicate nonce revelation fails with `Conflicting_nonce_revelation`
- C7: counter in the past — fails with `Counter_in_the_past`
- C8: fee > balance — fails with `Balance_too_low`
- C9: valid op — fee deducted from balance
- C10: content failure — fee still deducted (unconditional)
- C11: gas_limit > block budget — fails with `Block_quota_exceeded`
- C12: ballot in Proposal period — fails with `Wrong_voting_period_kind`
- C13: proposals from non-delegate — fails with `Proposals_from_unregistered_delegate`
- C14: nonce too early — fails with `Too_early_revelation`
- C15: valid revelation — baker balance increases (tip credited)

## Key design decisions

1. **`address = Z`** — protocol uses typed keys (`Slot.t`, `Public_key_hash.t`, etc.);
   for the model, any linear order suffices; `Z` provides `Z.eqb` directly and is
   standard in Rocq stdlib.

2. **4-field `conflict_state` and `apply_state`** — mirrors the four conflict passes
   in `validate.ml`: consensus, voting, anonymous, manager.  Each pass tracks its
   own seen/applied set independently.

3. **`vres` instead of `result`** — Rocq's `sum` extracts to OCaml's `result` with
   constructor order mismatch (`inl → Error`, `inr → Ok`).  A custom `vres_result`
   avoids this.

4. **4 separate `validate_all_X_ok` lemmas** — one per pass, rather than one combined
   lemma, keeps each proof readable while avoiding duplication through symmetry.
   `apply_all_nodups_ok` takes 8 hypotheses (NoDup + disjoint for each pass).

5. **No `simpl` on validate_op internals** — `simpl` normalises `Z.eqb` to `Zeq_bool`
   which breaks `rewrite`-based proofs.  `cbn [validate_all]` + explicit `rewrite` on
   `validate_op` result is used instead.
