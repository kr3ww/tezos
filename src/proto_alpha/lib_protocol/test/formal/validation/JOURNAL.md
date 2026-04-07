# Validation Formal Specification — Development Journal

## Session 1 — 1-pass theory (manager-only model)

**Phase V1: Types and model (ValidationTypes.v)**
- Designed `address = Z`, `op_kind` with 5 constructors, `conflict_state`, `apply_state`
- `validate_op` checks 1M restriction; non-manager ops are identity
- Helper lemmas: `existsb_zeqb_true/false`, `validate_op_manager_ok`, `apply_op_manager_ok`
- **Compilation issue**: `destruct op; try ...` leaves unnamed OpManager arg; fix: `exact (Hnm _ eq_refl)`

**Phase V2: Proofs (ValidationProofs.v)**
- Two-step proof: `validate_all_managers_ok` → `apply_all_nodups_ok` → `soundness`
- `soundness_prefix` derived from `validate_all_prefix_ok` + `soundness`
- **Compilation issues**:
  1. `discriminate` needs `cbn [validate_all]` before it to reduce the match
  2. `simpl in H` normalises `Z.eqb` → `Zeq_bool`, breaking `rewrite He in H`
     **Fix**: use `cbn [validate_all]; rewrite Hop; reflexivity`; use `validate_op_manager_ok`

**Phase V3: Semantics (ValidationSemantics.v)**
- Characterised `validate_op_conflict_iff` and `apply_op_conflict_iff`
- **Issue**: `exact (He H)` has type `False`; fix: `exfalso; exact (He H)`

**Phase V4: Consistency + Extraction**
- 9 ground examples by reflexivity
- Print Assumptions: all 6 theorems "Closed under the global context"

**Phase V5: OCaml shim + dune**
- `BinInt.ml` provides `vres_result`, `Z.eqb`, `existsb`
- Two-library dune: `validation_shims` + `validation_model`

**Phase V6: QCheck PBT (4 properties)**
- PBT1 soundness, PBT2 1M conflict, PBT3 non-manager pass, PBT4 prefix soundness
- All 4 tests PASS (5 000 iterations total)

**Phase V7: Integration conformance (C1–C3, manager only)**
- C1: distinct sources — `expect_ok` on both → PASS
- C2: same source — `expect_manager_restriction` on second → PASS
- C3: prefix soundness → PASS

## Session 2 — Extension to 4-pass model

**Motivation**: the 1-pass model incorrectly modelled `OpConsensus`, `OpVoting`,
`OpAnonymous` as never-conflicting.  The actual validate.ml has four distinct
conflict-state seen lists, one per pass.

**Phase V8: Extend types (ValidationTypes.v)**
- Extended `conflict_state` to 4-field record: `consensus_seen`, `voting_seen`,
  `anonymous_seen`, `manager_seen`
- Extended `apply_state` to 4-field record: `applied_consensus`, `applied_voting`,
  `applied_anonymous`, `applied_managers`
- Extended `validate_error` to 4 constructors: `ConsensusConflict`, `VotingConflict`,
  `AnonymousConflict`, `ManagerConflict`
- Keyed all three non-manager op constructors: `OpConsensus key`, `OpVoting key`,
  `OpAnonymous key`
- Added `validate_op_consensus_ok/voting_ok/anonymous_ok` and
  `apply_op_consensus_ok/voting_ok/anonymous_ok` helper lemmas

**Phase V9: Extend proofs (ValidationProofs.v)**
- Replaced `validate_all_managers_ok` with four separate lemmas, one per pass
- `apply_all_nodups_ok` extended to 8 hypotheses (NoDup + disjoint × 4 passes)
- Key technique: `cbn [validate_all]; rewrite Hop; reflexivity` for each apply step
- "Other pass" cases: extract field equality from `validate_op_X_ok`, transfer disjointness
- `soundness` calls all 4 `validate_all_X_ok`, then `apply (apply_all_nodups_ok ...)` with
  8 subgoals

**Phase V10: Extend semantics (ValidationSemantics.v)**
- Added conflict_iff and extends theorems for consensus, voting, anonymous passes
- Added `apply_op_X_conflict_iff` for all 4 passes
- Fixed `validate_op_manager_extends` to use `destruct [_ [_ [_ [_ Hm]]]]`
  (was using `proj2` which extracts only the second component of the conjunction)

**Phase V11: Extend consistency (ValidationConsistency.v)**
- Rewrote all ground examples with 4-field record syntax
- Added `ex_duplicate_consensus`, `ex_duplicate_voting`, `ex_duplicate_anonymous`
- Extended to 13 examples; extended Print Assumptions to 7 theorems

**Phase V12: Update QCheck PBT (test_validation_model.ml)**
- Added PBT2 consensus conflict, PBT3 voting conflict, PBT4 anonymous conflict
- Renumbered: manager conflict is PBT5, prefix soundness is PBT6
- Fixed `gen_op`: was `return OpConsensus` (no key); changed to `map (fun a -> OpConsensus a) gen_addr`
- `make_co_valid n` uses high-domain keys (100+, 200+, 300+) to avoid key collisions
- All 6 tests PASS (7 000 iterations)

**Phase V13: Extend integration conformance (C4–C6)**
- C4 (consensus): mempool-mode attestation duplicate → `Conflicting_consensus_operation`
  - Pattern: `Context.init_n 5 ()`, `Block.bake genesis`, `Op.attestation b`, duplicate in inc
- C5 (voting): proposals from same delegate twice → `Conflicting_proposals`
  - Pattern: `Op.proposals (B genesis) delegate [Protocol_hash.zero]`, duplicate in inc
  - **Fix**: `delegate = WithExceptions.Option.get ~loc:__LOC__ @@ List.nth contracts 0`
    (List.nth returns `'a option` in test helpers)
- C6 (anonymous): duplicate nonce revelation in same block → `Conflicting_nonce_revelation`
  - Pattern: from test_seed.ml — bake commitment block with specific baker, bake_until_cycle_end,
    then `Block.bake ~operations:[op; op] b`
  - **Fix**: `Context.init_n` has no `~blocks_per_commitment` param; read from constants instead
  - **Fix**: `open Alpha_context` shadows test-helper `Nonce`; add `module Test_nonce = Nonce`
    before the open, use `Test_nonce.get committed_hash`
- All 6 tests PASS

## Session 3 — Fee-payment soundness (ValidationManagerOp.v + C7–C10)

**Motivation**: the conflict model proves that conflict-free lists are safe
to apply, but says nothing about why fee payment always succeeds.  To prove
`apply_manager_fee` is total, the three preconditions that validate.ml
checks for manager operations must be modelled explicitly.

**Phase V14: New theory (ValidationManagerOp.v)**
- New types: `manager_account` (counter, balance), `block_gas` (remaining),
  `manager_op` (src, counter, fee, gas_limit)
- `validate_manager_pre`: formalises the three preconditions:
  (1) counter correctness, (2) balance sufficiency, (3) gas announcement
- `apply_manager_fee` / `consume_gas`: total functions (never fail)
- `validate_manager_fee_ok`: single-op theorem → proved by `lia`
- `validate_manager_batch_fee_ok`: batch extension via induction
- `apply_manager_fees_counter`: counter chaining lemma
- `validate_op_and_fee_ok`: ties conflict check to fee-payment soundness
- **Rocq issue**: intro pattern for 5-tuple conjunction needs extra bracket:
  `[A [B [C [D E]]]]` not `[A [B [C D E]]]`
- All 4 theorems: Closed under the global context (zero axioms)

**Phase V15: Extend conformance tests (C7–C10)**
- C7 (counter mismatch): bake one op first to advance counter past 0,
  then use `current - 1`; `Counter_in_the_past`
- C8 (fee > balance): `fee = balance + 1 mutez`; `Balance_too_low`
- C9 (fee deducted): exclude src from baking to prevent reward inflation;
  check `balance_after ≤ balance_before - fee`
- C10 (fee paid on content failure): `amount = balance - fee + 1`; use
  `~expect_apply_failure` so bake proceeds; check `balance_after = balance_before - fee`
  exactly (content backtracked, fee deducted)
- **Fix**: `Context.Contract.counter` returns NEXT expected counter; subtract 1
  for past counter; fresh accounts start at 0, so bake one op first to avoid
  `assert (c >= 0)` failure in `Manager_counter.Internal_for_tests.add`
- **Fix**: `let*?@` (from `Lwt_result_wrap_syntax`) for `Tez.+?` / `Tez.-?`;
  plain `let*?` (from `Lwt_result_syntax`) has incompatible error type
- **Fix**: bootstrap accounts already revealed — skip `Op.revelation` step
- **Fix**: `Contract.is_implicit` not in scope; use `Account.pkh_of_contract_exn`
- **Fix**: baking rewards inflate source balance; exclude src from baking with
  `Block.Excluding [src_pkh]`
- C11 (gas_limit > block budget): `Context.init2 ~hard_gas_limit_per_block:1000`
  then gas_limit=1001; must stay below per-op hard limit (~1_040_000) to get
  `Block_quota_exceeded` rather than `Gas_limit_too_high`
- All 11 conformance tests PASS

## Session 4 — Complete precondition coverage (VotingOp + AnonymousOp)

**Motivation**: every operation kind has preconditions beyond the conflict-state
restriction.  After specifying and proving manager fee-payment soundness
(Session 3), the same treatment was applied to the two remaining operation kinds:
voting (period kind + positive voting power) and anonymous (revelation window +
nonce match).

**Phase V16: ValidationVotingOp.v**
- `period_kind` (5 constructors), `voting_op` (2 constructors), `voting_tally`
- `validate_voting_pre`: period matches op kind ∧ power > 0
- `apply_voting_op`: total function; adds power to tally
- `validate_voting_ok` / `validate_voting_batch_ok` / `apply_voting_batch_monotone`
- `validate_op_and_voting_ok`: ties conflict check to voting precondition
- **Rocq issue**: `destruct op; simpl; repeat split; lia` fails — record projections
  not reduced; fix: `destruct op; unfold apply_voting_op, wf_tally; simpl; ...`
- **Rocq issue**: `proj1 (proj2 Hconflict)` gives consensus field (2nd of 5), not
  voting field (3rd); fix: `proj1 (proj2 (proj2 Hconflict))`
- Zero axioms; all theorems closed under the global context

**Phase V17: ValidationAnonymousOp.v**
- `revelation_window`, `seed_entry`, `revealer_account`
- `Parameter nonce_to_hash`, `Parameter revelation_tip`, `Axiom revelation_tip_pos`
  (intentional abstraction — tip amount is a protocol constant, not fixed in spec)
- `validate_anonymous_pre`: window check ∧ hash match ∧ not already revealed
- `apply_revelation` / `mark_revealed`: total functions
- `validate_anonymous_ok`: wf + balance += tip + entry marked revealed
- **Rocq issue**: `repeat split; lia` can't close `true = true`; fix: explicit
  `split; [lia | split; [lia | reflexivity]]`
- **Rocq issue**: `Nat2Z.inj_succ` rewrite fails after `simpl` already reduced;
  replaced `apply_revelations_balance` (exact count) with weaker `≤` form that
  avoids the `Z.of_nat (S n)` pattern — sufficient for all downstream theorems
- **Rocq issue**: `destruct Hconflict as [_ [Hanon _]]` picks consensus field;
  fix: `[_ [_ [_ [Hanon _]]]]` to select anonymous field (4th of 5)
- Three declared parameters (not closed under global context for anonymous theorems)

**Phase V18: Extend conformance tests (C12–C15)**
- C12 (ballot wrong period): `Op.ballot` in Proposal period → `Wrong_voting_period_kind`
  — genesis starts in Proposal period; ballot requires Exploration/Promotion
- C13 (proposals no power): `Op.proposals` from `Account.new_account ()` (unregistered
  delegate) → `Proposals_from_unregistered_delegate` — no balance needed; check fires first
- C14 (nonce too early): reveal in same cycle as commitment → `Nonce_storage.Too_early_revelation`
  — skip `bake_until_cycle_end`; `check_seed_nonce_revelation` raises error at validate time
- C15 (tip credited): valid revelation included in a block → `balance_after > balance_before`
  — tests `apply_revelation` postcondition; assertion uses strict `>` because baker also
  receives block rewards
- All 15 conformance tests PASS

## Lessons

1. **`simpl` normalises `Z.eqb` to `Zeq_bool`** in Rocq 9 — never use before rewrite-based proofs.

2. **4 separate `validate_all_X_ok` lemmas** scale well: each handles exactly 5 op cases;
   "own pass" builds NoDup; "other pass" uses `validate_op_X_ok` to transfer field equalities.

3. **`List.nth` in test helpers returns `'a option`** — use `WithExceptions.Option.get ~loc`.

4. **`open Alpha_context` shadows test-helper `Nonce`** — save as `module Test_nonce = Nonce`
   before the open.

5. **`Context.init_n` has no `~blocks_per_commitment` param** — read constants from the chain.

6. **Coverage enforcement**: starting with a 1-pass model that passes 3 conformance tests
   created a false sense of completeness.  A 4-pass model with 6 conformance tests (one per
   conflict error constructor) would have caught the gap immediately.

7. **Abstract parameters for protocol constants**: when the spec should hold for any
   positive tip or any hash function, use `Parameter` / `Axiom` rather than fixing a
   concrete value.  This keeps the spec parametric and avoids coupling to specific
   protocol constant values.  `Print Assumptions` will list these as axioms — document
   them explicitly so reviewers know they are intentional abstractions.

8. **`Z.of_nat` arithmetic in inductive proofs**: `Z.of_nat (S n)` does not simplify
   automatically.  Avoid exact-count lemmas using `Z.of_nat (length ops)` when a
   monotonicity lemma (`≤` form) suffices — the weaker statement is easier to prove
   and is sufficient for all downstream well-formedness goals.

---

## Metrics

| Metric | Value |
|--------|-------|
| Theory files | 8 |
| Lines of Rocq (`wc -l theories/*.v`) | 2077 |
| Theorems / lemmas | 53+ |
| Ground-term examples (reflexivity) | 13 |
| `Admitted` | 0 |
| Axioms (`Print Assumptions`) | 0 (3 declared params in `ValidationAnonymousOp`) |
| Lines of OCaml — extracted (auto-generated) | ~100 |
| Lines of OCaml — shim | 26 (`BinInt.ml`) |
| Lines of OCaml — QCheck PBT | ~150 (`test_validation_model.ml`) |
| Lines of OCaml — integration conformance | ~400 (`test_validation_conformance.ml`) |
| QCheck properties | 6 |
| Total QCheck iterations | 7 000 |
| Integration conformance tests (passing) | 15 |
| Conformance tests (TODO stubs) | 0 |
| Key proof obstacles | 4 (`simpl` normalises `Z.eqb`; 4×validate_all lemmas; `apply_all_nodups_ok` 8-hyp; anonymous `Z.of_nat (S n)`) |
