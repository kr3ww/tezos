(** CLSTRefinement — Simulation proof between CLSTModel and CLSTSpec.

    The abstraction function [alpha : clst_state → spec_state] maps each
    concrete field to the corresponding spec field.

    For each executable transition [do_X] in CLSTModel, we prove that if
    [do_X m ... = Some m'] (or [m'] for total transitions) then the
    corresponding relational spec transition holds at [alpha m] and [alpha m'].

    The lemmas are the "forward simulation" or "refinement" direction:
      concrete execution → spec relation holds.

    Redeem is the only lemma that requires [wf_state m] as a hypothesis
    (to prove [u ≤ sp_supply], which follows from the balance guard plus
    supply conservation).
*)

From Stdlib Require Import ZArith List Bool Lia.
Require Import CLSTSpec.CLSTSpec.
Require Import CLSTSpec.CLSTModel.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   Abstraction function
   ========================================================================= *)

(** Project a concrete [clst_state] to the abstract [spec_state] by
    keeping all common fields and dropping the per-user token ledger. *)
Definition alpha (m : clst_state) : spec_state :=
  {| sp_staking     := m.(cs_staking);
     sp_supply      := m.(cs_supply);
     sp_frozen      := m.(cs_frozen);
     sp_finalizable := m.(cs_finalizable);
  |}.

(* =========================================================================
   Simulation: T1 Deposit
   ========================================================================= *)

Lemma deposit_refines (s s' : clst_state) (addr : address) (delta : Z) :
    do_deposit s addr delta = Some s' ->
    spec_deposit delta (alpha s) (alpha s').
Proof.
  unfold do_deposit, alpha.
  destruct (delta <? 0) eqn:Hd; [discriminate|].
  intro H. injection H as <-.
  apply Z.ltb_ge in Hd.
  apply SpecDeposit; simpl; reflexivity || lia.
Qed.

(* =========================================================================
   Simulation: T2 Reward
   ========================================================================= *)

Lemma reward_refines (s s' : clst_state) (reward : Z) :
    do_reward s reward = Some s' ->
    spec_reward reward (alpha s) (alpha s').
Proof.
  unfold do_reward, alpha.
  destruct (reward <? 0) eqn:Hr; [discriminate|].
  intro H. injection H as <-.
  apply Z.ltb_ge in Hr.
  apply SpecReward; simpl; reflexivity || lia.
Qed.

(* =========================================================================
   Simulation: T3 Redeem
   ========================================================================= *)

(** Redeem simulation requires [wf_state s] to derive [u ≤ sp_supply (alpha s)]
    from the balance guard and supply conservation. *)
Lemma redeem_refines (s s' : clst_state) (addr : address) (u : Z) (cycle : Z) :
    wf_state s ->
    do_redeem s addr u cycle = Some s' ->
    spec_redeem u cycle (alpha s) (alpha s').
Proof.
  unfold do_redeem, alpha, wf_state.
  intros (Hnd & Hnn & _ & _ & _ & Hcons & _).
  destruct (u <? 0) eqn:Hu; [discriminate|].
  apply Z.ltb_ge in Hu.
  set (bal := ledger_get s.(cs_ledger) addr).
  destruct (bal <? u) eqn:Hbal; [discriminate|].
  apply Z.ltb_ge in Hbal.
  intro H. injection H as <-.
  (* u ≤ sp_supply (alpha s) = cs_supply s *)
  assert (Hule : u <= s.(cs_supply)).
  { rewrite <- Hcons.
    apply Z.le_trans with bal.
    - exact Hbal.
    - apply ledger_get_le_sum. exact Hnn. }
  apply SpecRedeem; simpl; try reflexivity; try lia.
Qed.

(* =========================================================================
   Simulation: FA2.1 Transfer
   ========================================================================= *)

Lemma transfer_refines (s s' : clst_state) (from_ to_ : address) (amount : Z) :
    do_transfer s from_ to_ amount = Some s' ->
    spec_fa2_transfer (alpha s) (alpha s').
Proof.
  unfold do_transfer, alpha.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get s.(cs_ledger) from_ <? amount); [discriminate|].
  intro H. injection H as <-.
  apply SpecFA2Transfer; simpl; reflexivity.
Qed.

(* =========================================================================
   Simulation: T4 Finalize
   ========================================================================= *)

Lemma finalize_refines (s : clst_state) (cycle : Z) :
    spec_finalize cycle (alpha s) (alpha (do_finalize s cycle)).
Proof.
  unfold do_finalize, alpha. simpl.
  apply SpecFinalize; simpl; reflexivity.
Qed.

(* =========================================================================
   Simulation: T5 Slash
   ========================================================================= *)

Lemma slash_refines (s s' : clst_state) (penalty : Z) :
    do_slash s penalty = Some s' ->
    spec_slash penalty (alpha s) (alpha s').
Proof.
  unfold do_slash, alpha.
  destruct (penalty <? 0) eqn:Hp; [discriminate|].
  apply Z.ltb_ge in Hp.
  destruct (s.(cs_staking) <? penalty) eqn:Hple; [discriminate|].
  apply Z.ltb_ge in Hple.
  intro H. injection H as <-.
  apply SpecSlash; simpl; try reflexivity; try lia.
Qed.

(* =========================================================================
   Coherence: alpha of empty_clst is empty_spec
   ========================================================================= *)

Lemma alpha_empty : alpha empty_clst = empty_spec.
Proof. unfold alpha, empty_clst, empty_spec. reflexivity. Qed.
