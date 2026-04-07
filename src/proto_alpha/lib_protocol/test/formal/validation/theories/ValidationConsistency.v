(** ValidationConsistency — Ground witnesses and axiom audit.

    Proves:
    1. [spec_is_inhabited]: the empty list witnesses [co_valid], ruling out
       vacuous theorems.
    2. Ground-term examples: specific operation sequences with known outcomes,
       checkable by [reflexivity] (regression suite).  Covers all four conflict
       passes (consensus, voting, anonymous, manager) and mixed sequences.
    3. [Print Assumptions] on key theorems — must return
       "Closed under the global context" (zero axioms).
*)

From ValidationSpec Require Import ValidationTypes ValidationProofs ValidationSemantics.
From Stdlib Require Import ZArith List Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   1. Inhabited witness
   ========================================================================= *)

Theorem spec_is_inhabited : co_valid [].
Proof. exact co_valid_nil. Qed.

(* =========================================================================
   2. Ground-term examples
   ========================================================================= *)

(** Example 1: empty list validates to empty_cs *)
Example ex_validate_nil :
    validate_all empty_cs [] = inr empty_cs.
Proof. reflexivity. Qed.

(** Example 2: two distinct managers — validate succeeds *)
Example ex_two_distinct_managers :
    validate_all empty_cs [OpManager 0; OpManager 1] =
    inr {| consensus_seen  := [];
           voting_seen     := [];
           anonymous_seen  := [];
           manager_seen    := [1; 0] |}.
Proof. reflexivity. Qed.

(** Example 3: duplicate manager — validate fails with ManagerConflict *)
Example ex_duplicate_manager :
    validate_all empty_cs [OpManager 0; OpManager 0] =
    inl (ManagerConflict 0).
Proof. reflexivity. Qed.

(** Example 4: two distinct consensus keys — validate succeeds *)
Example ex_two_distinct_consensus :
    validate_all empty_cs [OpConsensus 10; OpConsensus 20] =
    inr {| consensus_seen  := [20; 10];
           voting_seen     := [];
           anonymous_seen  := [];
           manager_seen    := [] |}.
Proof. reflexivity. Qed.

(** Example 5: duplicate consensus key — validate fails with ConsensusConflict *)
Example ex_duplicate_consensus :
    validate_all empty_cs [OpConsensus 10; OpConsensus 10] =
    inl (ConsensusConflict 10).
Proof. reflexivity. Qed.

(** Example 6: duplicate voting key — validate fails with VotingConflict *)
Example ex_duplicate_voting :
    validate_all empty_cs [OpVoting 3; OpVoting 3] =
    inl (VotingConflict 3).
Proof. reflexivity. Qed.

(** Example 7: duplicate anonymous key — validate fails with AnonymousConflict *)
Example ex_duplicate_anonymous :
    validate_all empty_cs [OpAnonymous 7; OpAnonymous 7] =
    inl (AnonymousConflict 7).
Proof. reflexivity. Qed.

(** Example 8: mixed ops with distinct keys per pass — succeeds *)
Example ex_mixed_ops :
    validate_all empty_cs
      [OpConsensus 1; OpManager 5; OpVoting 2; OpManager 7; OpAnonymous 3] =
    inr {| consensus_seen  := [1];
           voting_seen     := [2];
           anonymous_seen  := [3];
           manager_seen    := [7; 5] |}.
Proof. reflexivity. Qed.

(** Example 9: apply two distinct managers — succeeds *)
Example ex_apply_two_managers :
    apply_all empty_as [OpManager 0; OpManager 1] =
    Some {| applied_consensus := [];
            applied_voting    := [];
            applied_anonymous := [];
            applied_managers  := [1; 0] |}.
Proof. reflexivity. Qed.

(** Example 10: apply duplicate manager — fails with None *)
Example ex_apply_duplicate_manager :
    apply_all empty_as [OpManager 0; OpManager 0] = None.
Proof. reflexivity. Qed.

(** Example 11: apply duplicate consensus key — fails with None *)
Example ex_apply_duplicate_consensus :
    apply_all empty_as [OpConsensus 5; OpConsensus 5] = None.
Proof. reflexivity. Qed.

(** Example 12: soundness on a concrete mixed witness *)
Example ex_soundness_witness :
    co_valid [OpConsensus 1; OpManager 5; OpVoting 2; OpAnonymous 3; OpManager 7].
Proof.
  exists {| consensus_seen  := [1];
            voting_seen     := [2];
            anonymous_seen  := [3];
            manager_seen    := [7; 5] |}.
  reflexivity.
Qed.

(** Example 13: prefix soundness — co-valid prefix is safe *)
Example ex_prefix_safe :
    safe_to_apply [OpConsensus 1; OpManager 5; OpVoting 2].
Proof.
  apply (soundness_prefix
    [OpConsensus 1; OpManager 5; OpVoting 2]
    [OpAnonymous 3; OpManager 7]).
  exists {| consensus_seen  := [1];
            voting_seen     := [2];
            anonymous_seen  := [3];
            manager_seen    := [7; 5] |}.
  reflexivity.
Qed.

(* =========================================================================
   3. Print Assumptions audit
   ========================================================================= *)

Print Assumptions soundness.
Print Assumptions soundness_prefix.
Print Assumptions validate_op_consensus_conflict_iff.
Print Assumptions validate_op_manager_conflict_iff.
Print Assumptions apply_op_manager_conflict_iff.
Print Assumptions co_valid_nil.
Print Assumptions validate_all_suffix_ok.
