(** TokenConsistency — Ground-term witnesses and axiom audit.

    Proves:
    1. [spec_is_inhabited]: the empty state witnesses [conservation ∧ well_formed],
       ruling out vacuous theorems.
    2. Ground-term examples: specific transfer sequences with known outcomes,
       checkable by [reflexivity] (regression suite).
    3. [Print Assumptions] on key theorems — must return
       "Closed under the global context" (zero axioms).
*)

From TokenSpec Require Import TokenTypes TokenProofs TokenSemantics.
From Stdlib Require Import ZArith List Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   1. Inhabited witness
   ========================================================================= *)

Lemma empty_state_conservation : conservation empty_state.
Proof. unfold conservation, empty_state, ledger_sum. reflexivity. Qed.

Lemma empty_state_well_formed : well_formed empty_state.
Proof.
  repeat split.
  - intros a v Hin. simpl in Hin. contradiction.
  - simpl. constructor.
  - simpl. lia.
Qed.

Theorem spec_is_inhabited : exists st, conservation st /\ well_formed st.
Proof.
  exists empty_state.
  exact (conj empty_state_conservation empty_state_well_formed).
Qed.

(* =========================================================================
   2. Ground-term examples
   ========================================================================= *)

(** Example 1: mint 10 to account 0. *)
Example ex_mint_10 :
    do_mint empty_state 0 10 = inr
      {| balances := [(0, 10)]; total_supply := 10 |}.
Proof. reflexivity. Qed.

(** Example 2: burn 5 from account 0 (after minting 10). *)
Example ex_burn_5 :
    let st1 := {| balances := [(0, 10)]; total_supply := 10 |} in
    do_burn st1 0 5 = inr
      {| balances := [(0, 5)]; total_supply := 5 |}.
Proof. reflexivity. Qed.

(** Example 3: move 3 from account 0 to account 1. *)
Example ex_move_3 :
    let st := {| balances := [(0, 10)]; total_supply := 10 |} in
    do_move st 0 1 3 = inr
      {| balances := [(1, 3); (0, 7)]; total_supply := 10 |}.
Proof. reflexivity. Qed.

(** Example 4: burn fails on insufficient balance. *)
Example ex_burn_fails :
    let st := {| balances := [(0, 3)]; total_supply := 3 |} in
    do_burn st 0 5 = inl (InsufficientBalance 0 3 5).
Proof. reflexivity. Qed.

(** Example 5: move fails on insufficient balance. *)
Example ex_move_fails :
    let st := {| balances := [(0, 2)]; total_supply := 2 |} in
    do_move st 0 1 5 = inl (InsufficientBalance 0 2 5).
Proof. reflexivity. Qed.

(** Example 6: sequence mint → move → burn preserves conservation. *)
Example ex_sequence :
    let st0 := empty_state in
    let st1 := match do_mint st0 0 100 with inr s => s | inl _ => st0 end in
    let st2 := match do_move st1 0 1 40 with inr s => s | inl _ => st1 end in
    let st3 := match do_burn st2 1 40 with inr s => s | inl _ => st2 end in
    st3.(total_supply) = 60 /\ ledger_get st3.(balances) 0 = 60.
Proof. split; reflexivity. Qed.

(* =========================================================================
   3. Print Assumptions audit
   ========================================================================= *)

Print Assumptions transfer_preserves_conservation.
Print Assumptions transfer_preserves_well_formed.
Print Assumptions spec_is_inhabited.
Print Assumptions transfer_mint_increases_supply.
Print Assumptions transfer_burn_decreases_supply.
Print Assumptions transfer_move_preserves_supply.
Print Assumptions invariant_preserved.
Print Assumptions transfer_n_preserves_conservation.
Print Assumptions transfer_preserves_no_overflow.
