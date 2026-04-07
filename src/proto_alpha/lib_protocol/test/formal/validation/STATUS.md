# Validation Formal Spec — Status

## Summary

Eight Rocq theories formalise the validate.ml / apply.ml **4-pass conflict model**
(consensus, voting, anonymous, manager) **plus per-operation precondition soundness**
for all three non-manager operation kinds (manager fee-payment, voting tally, nonce
revelation tip).  All theorems are proved without axioms or `Admitted` (anonymous
theory uses three declared parameters: `nonce_to_hash`, `revelation_tip`,
`revelation_tip_pos`).  Extraction to OCaml compiles.  Six QCheck properties pass.
Fifteen integration conformance tests pass (C1–C15).

## Theorems

| Name | File | Statement |
|------|------|-----------|
| `validate_all_consensus_ok` | ValidationProofs | validate success → consensus keys pairwise distinct and disjoint from seen |
| `validate_all_voting_ok` | ValidationProofs | validate success → voting keys pairwise distinct and disjoint from seen |
| `validate_all_anonymous_ok` | ValidationProofs | validate success → anonymous keys pairwise distinct and disjoint from seen |
| `validate_all_managers_ok` | ValidationProofs | validate success → manager sources pairwise distinct and disjoint from seen |
| `apply_all_nodups_ok` | ValidationProofs | NoDup + disjoint for all 4 passes → apply_all succeeds |
| `soundness` | ValidationProofs | `co_valid ops → safe_to_apply ops` |
| `validate_all_prefix_ok` | ValidationProofs | validate_all on a prefix succeeds if it succeeds on the full list |
| `soundness_prefix` | ValidationProofs | any prefix of a co-valid list is safe to apply |
| `validate_manager_fee_ok` | ValidationManagerOp | `validate_manager_pre acc op gas → wf_account (apply_manager_fee acc op) ∧ counter incremented ∧ wf_gas (consume_gas gas op)` |
| `validate_manager_batch_fee_ok` | ValidationManagerOp | batch extension: all fee payments succeed when sequential precondition holds |
| `apply_manager_fees_counter` | ValidationManagerOp | after n fee payments, counter = initial_counter + n |
| `validate_op_and_fee_ok` | ValidationManagerOp | conflict check + precondition → fee payment wf + manager_seen updated |
| `validate_voting_ok` | ValidationVotingOp | `validate_voting_pre ∧ wf_tally → wf_tally t' ∧ tally increased by power` |
| `validate_voting_batch_ok` | ValidationVotingOp | batch: all preconditions → final tally wf |
| `apply_voting_batch_monotone` | ValidationVotingOp | batch: tallies never decrease |
| `validate_op_and_voting_ok` | ValidationVotingOp | conflict check + voting precondition → wf tally + voting_seen updated |
| `validate_anonymous_ok` | ValidationAnonymousOp | `validate_anonymous_pre ∧ wf → wf acc' ∧ balance += tip ∧ entry marked revealed` |
| `validate_anonymous_batch_ok` | ValidationAnonymousOp | batch: all preconditions → final account wf |
| `apply_revelations_monotone` | ValidationAnonymousOp | batch: balance never decreases |
| `validate_op_and_revelation_ok` | ValidationAnonymousOp | conflict check + revelation precondition → wf balance + anonymous_seen updated |
| `validate_op_consensus_conflict_iff` | ValidationSemantics | consensus conflict iff key already in consensus_seen |
| `validate_op_voting_conflict_iff` | ValidationSemantics | voting conflict iff key already in voting_seen |
| `validate_op_anonymous_conflict_iff` | ValidationSemantics | anonymous conflict iff key already in anonymous_seen |
| `validate_op_manager_conflict_iff` | ValidationSemantics | manager conflict iff source already in manager_seen |
| `validate_op_noop_ok` | ValidationSemantics | OpNoop always validates without state change |
| `validate_op_consensus_extends` | ValidationSemantics | success extends consensus_seen |
| `validate_op_voting_extends` | ValidationSemantics | success extends voting_seen |
| `validate_op_anonymous_extends` | ValidationSemantics | success extends anonymous_seen |
| `validate_op_manager_extends` | ValidationSemantics | success extends manager_seen |
| `apply_op_consensus_conflict_iff` | ValidationSemantics | consensus apply fails iff key already applied |
| `apply_op_voting_conflict_iff` | ValidationSemantics | voting apply fails iff key already applied |
| `apply_op_anonymous_conflict_iff` | ValidationSemantics | anonymous apply fails iff key already applied |
| `apply_op_manager_conflict_iff` | ValidationSemantics | manager apply fails iff source already applied |
| `apply_op_noop_ok` | ValidationSemantics | OpNoop always applies without state change |
| `validate_all_nil` | ValidationSemantics | empty list always validates |
| `apply_all_nil` | ValidationSemantics | empty list always applies |
| `co_valid_nil` | ValidationSemantics | empty list is co-valid |
| `safe_to_apply_nil` | ValidationSemantics | empty list is safe to apply |
| `validate_all_suffix_ok` | ValidationSemantics | suffix of a validating concat validates from intermediate state |
| `spec_is_inhabited` | ValidationConsistency | co_valid [] (non-vacuous witness) |
| `existsb_zeqb_true/false` | ValidationTypes | membership characterisation for address lists |
| `validate_op_consensus_ok` | ValidationTypes | validate_op on consensus: disjointness + update |
| `validate_op_voting_ok` | ValidationTypes | validate_op on voting: disjointness + update |
| `validate_op_anonymous_ok` | ValidationTypes | validate_op on anonymous: disjointness + update |
| `validate_op_manager_ok` | ValidationTypes | validate_op on manager: disjointness + update |
| `apply_op_consensus_ok` | ValidationTypes | apply_op on consensus: disjointness + update |
| `apply_op_voting_ok` | ValidationTypes | apply_op on voting: disjointness + update |
| `apply_op_anonymous_ok` | ValidationTypes | apply_op on anonymous: disjointness + update |
| `apply_op_manager_ok` | ValidationTypes | apply_op on manager: disjointness + update |

## Ground-term examples (ValidationConsistency.v)

| Example | Rocq statement | Result |
|---------|---------------|--------|
| `ex_validate_nil` | `validate_all empty_cs [] = inr empty_cs` | reflexivity |
| `ex_two_distinct_managers` | `validate_all empty_cs [OpManager 0; OpManager 1] = inr {| manager_seen := [1; 0]; ... |}` | reflexivity |
| `ex_duplicate_manager` | `validate_all empty_cs [OpManager 0; OpManager 0] = inl (ManagerConflict 0)` | reflexivity |
| `ex_two_distinct_consensus` | `validate_all empty_cs [OpConsensus 10; OpConsensus 20] = inr {| consensus_seen := [20; 10]; ... |}` | reflexivity |
| `ex_duplicate_consensus` | `validate_all empty_cs [OpConsensus 10; OpConsensus 10] = inl (ConsensusConflict 10)` | reflexivity |
| `ex_duplicate_voting` | `validate_all empty_cs [OpVoting 3; OpVoting 3] = inl (VotingConflict 3)` | reflexivity |
| `ex_duplicate_anonymous` | `validate_all empty_cs [OpAnonymous 7; OpAnonymous 7] = inl (AnonymousConflict 7)` | reflexivity |
| `ex_mixed_ops` | mixed distinct-key ops across all 4 passes | reflexivity |
| `ex_apply_two_managers` | `apply_all empty_as [OpManager 0; OpManager 1] = Some _` | reflexivity |
| `ex_apply_duplicate_manager` | `apply_all empty_as [OpManager 0; OpManager 0] = None` | reflexivity |
| `ex_apply_duplicate_consensus` | `apply_all empty_as [OpConsensus 5; OpConsensus 5] = None` | reflexivity |
| `ex_soundness_witness` | `co_valid [OpConsensus 1; OpManager 5; OpVoting 2; OpAnonymous 3; OpManager 7]` | exists witness |
| `ex_prefix_safe` | `safe_to_apply [OpConsensus 1; OpManager 5; OpVoting 2]` | prefix of co-valid |

## QCheck PBT (test/test_validation_model.ml)

| Test | Property | Count |
|------|----------|-------|
| PBT1 | `soundness`: co_valid ops → safe_to_apply ops | 2000 |
| PBT2 | consensus conflict: duplicate key → VErr | 1000 |
| PBT3 | voting conflict: duplicate key → VErr | 1000 |
| PBT4 | anonymous conflict: duplicate key → VErr | 1000 |
| PBT5 | manager conflict: duplicate source → VErr | 1000 |
| PBT6 | prefix soundness: prefix of co-valid → safe_to_apply | 1000 |

## Integration conformance tests (test/integration/test_validation_conformance.ml)

| Test | Formal model ref | Protocol error | Status |
|------|-----------------|----------------|--------|
| C1 | `ex_two_distinct_managers` | — (succeeds) | PASS |
| C2 | `ex_duplicate_manager` | `Manager_restriction` | PASS |
| C3 | `soundness_prefix` | — (succeeds) | PASS |
| C4 | `ex_duplicate_consensus` | `Conflicting_consensus_operation` | PASS |
| C5 | `ex_duplicate_voting` | `Conflicting_proposals` | PASS |
| C6 | `ex_duplicate_anonymous` | `Conflicting_nonce_revelation` | PASS |
| C7 | `validate_manager_pre` cond (1): counter correctness | `Counter_in_the_past` | PASS |
| C8 | `validate_manager_pre` cond (2): balance sufficiency | `Balance_too_low` | PASS |
| C9 | `validate_manager_fee_ok`: fee always deducted on valid op | balance ≤ balance_before − fee | PASS |
| C10 | `apply_manager_fee` unconditional: fee paid even when content fails | balance = balance_before − fee exactly | PASS |
| C11 | `validate_manager_pre` cond (3): gas_limit ≤ block.gas_remaining | `Block_quota_exceeded` | PASS |
| C12 | `validate_voting_pre` cond (2): period kind | `Wrong_voting_period_kind` | PASS |
| C13 | `validate_voting_pre` cond (1): power > 0 | `Proposals_from_unregistered_delegate` | PASS |
| C14 | `validate_anonymous_pre` cond (1): revelation window | `Too_early_revelation` | PASS |
| C15 | `validate_anonymous_ok`: tip credited on valid revelation | balance > balance_before | PASS |

## Build commands

```bash
# Compile Rocq theories
cd src/proto_alpha/lib_protocol/test/formal/validation
opam exec --switch rocq -- make

# Build OCaml extraction library
opam exec -- dune build src/proto_alpha/lib_protocol/test/formal/validation/extraction/

# Run QCheck tests
opam exec -- dune exec src/proto_alpha/lib_protocol/test/formal/validation/test/test_validation_model.exe

# Run integration conformance tests
opam exec -- dune exec src/proto_alpha/lib_protocol/test/integration/main.exe -- --file test_validation_conformance.ml
```

## Print Assumptions audit

### Closed under the global context (zero axioms)

- `soundness`
- `soundness_prefix`
- `validate_op_consensus_conflict_iff`
- `validate_op_manager_conflict_iff`
- `apply_op_manager_conflict_iff`
- `co_valid_nil`
- `validate_all_suffix_ok`
- `validate_manager_fee_ok`
- `validate_manager_batch_fee_ok`
- `apply_manager_fees_counter`
- `validate_op_and_fee_ok`
- `validate_voting_ok`
- `validate_voting_batch_ok`
- `apply_voting_batch_monotone`

### With declared parameters (ValidationAnonymousOp only)

`validate_anonymous_ok`, `validate_anonymous_batch_ok`, `apply_revelations_monotone`:
- `nonce_to_hash : nonce -> nonce_hash` — abstract hash function (concrete in protocol)
- `revelation_tip : Z` — abstract tip amount (concrete in protocol constants)
- `revelation_tip_pos` — positivity axiom for `revelation_tip`

These are intentional abstraction parameters: the spec is sound for *any* positive tip
value and *any* hash function, matching the protocol's parametric constants.

## Scope notes

- **Counter, balance, gas**: modelled in `ValidationManagerOp.v` — see fee-payment
  soundness theorems above.
- **Voting period and power**: modelled in `ValidationVotingOp.v` — period kind check +
  strictly positive voting power → tally well-formed and non-decreasing.
- **Nonce revelation window and tip**: modelled in `ValidationAnonymousOp.v` — window
  check + hash match → revealer balance increases by tip.
- **Signature validity**: intentionally out of scope (orthogonal to all preconditions).
- **Arbitrary-subset soundness**: `soundness_prefix` proves the prefix case.  Full
  permutation soundness is left as future work.

## Remaining Work

None within current scope.
