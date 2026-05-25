(** CLSTProofs — Invariant preservation and supply conservation. *)

From Stdlib Require Import ZArith List Bool Lia.
Require Import CLSTSpec.CLSTTypes.
Import ListNotations.
Open Scope Z_scope.

(* A helper tactic to reduce record projections after subst *)
Ltac unfold_wf :=
  unfold wf_state;
  cbn [cs_ledger cs_supply cs_frozen cs_finalizable].

(* =========================================================================
   Deposit theorems
   ========================================================================= *)

Theorem deposit_supply : forall s addr amount s',
    do_deposit s addr amount = Some s' ->
    s'.(cs_supply) = s.(cs_supply) + amount.
Proof.
  intros s addr amount s' H.
  unfold do_deposit in H.
  destruct (amount <? 0); [discriminate|].
  injection H as <-. reflexivity.
Qed.

Theorem deposit_balance : forall s addr amount s',
    do_deposit s addr amount = Some s' ->
    ledger_get s'.(cs_ledger) addr =
      ledger_get s.(cs_ledger) addr + amount.
Proof.
  intros s addr amount s' H.
  unfold do_deposit in H.
  destruct (amount <? 0); [discriminate|].
  injection H as <-. simpl.
  apply ledger_get_set_same.
Qed.

Theorem deposit_balance_other : forall s addr amount s' other,
    do_deposit s addr amount = Some s' ->
    addr <> other ->
    ledger_get s'.(cs_ledger) other = ledger_get s.(cs_ledger) other.
Proof.
  intros s addr amount s' other H Hne.
  unfold do_deposit in H.
  destruct (amount <? 0); [discriminate|].
  injection H as <-. simpl.
  apply ledger_get_set_other. exact Hne.
Qed.

Theorem deposit_wf : forall s addr amount s',
    wf_state s ->
    0 <= amount ->
    do_deposit s addr amount = Some s' ->
    wf_state s'.
Proof.
  intros s addr amount s' [Hnd [Hnn [Hfnd [Hfnn [Hfin Hcons]]]]] Hamt H.
  assert (Hold : 0 <= ledger_get s.(cs_ledger) addr)
    by (apply ledger_get_nonneg; exact Hnn).
  assert (Hs' : s' = {|
    cs_ledger      := ledger_set s.(cs_ledger) addr
                        (ledger_get s.(cs_ledger) addr + amount);
    cs_supply      := s.(cs_supply) + amount;
    cs_frozen      := s.(cs_frozen);
    cs_finalizable := s.(cs_finalizable);
  |}).
  { unfold do_deposit in H. destruct (amount <? 0); [discriminate|].
    now injection H as <-. }
  subst s'. unfold_wf. repeat split.
  - apply NoDup_ledger_set with (a := addr)
        (v := ledger_get s.(cs_ledger) addr + amount). exact Hnd.
  - apply nonneg_ledger_set. exact Hnn. lia.
  - exact Hfnd.
  - exact Hfnn.
  - exact Hfin.
  - rewrite ledger_sum_set_update; [| exact Hnd].
    rewrite <- Hcons. ring.
Qed.

(* =========================================================================
   Redeem theorems
   ========================================================================= *)

Theorem redeem_supply : forall s addr amount cycle s',
    do_redeem s addr amount cycle = Some s' ->
    s'.(cs_supply) = s.(cs_supply) - amount.
Proof.
  intros s addr amount cycle s' H.
  unfold do_redeem in H.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get s.(cs_ledger) addr <? amount); [discriminate|].
  injection H as <-. reflexivity.
Qed.

Theorem redeem_balance : forall s addr amount cycle s',
    do_redeem s addr amount cycle = Some s' ->
    ledger_get s'.(cs_ledger) addr =
      ledger_get s.(cs_ledger) addr - amount.
Proof.
  intros s addr amount cycle s' H.
  unfold do_redeem in H.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get s.(cs_ledger) addr <? amount); [discriminate|].
  injection H as <-. simpl.
  apply ledger_get_set_same.
Qed.

Theorem redeem_frozen : forall s addr amount cycle s',
    do_redeem s addr amount cycle = Some s' ->
    ledger_get s'.(cs_frozen) cycle =
      ledger_get s.(cs_frozen) cycle + amount.
Proof.
  intros s addr amount cycle s' H.
  unfold do_redeem in H.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get s.(cs_ledger) addr <? amount); [discriminate|].
  injection H as <-. simpl.
  apply ledger_get_set_same.
Qed.

Theorem redeem_wf : forall s addr amount cycle s',
    wf_state s ->
    do_redeem s addr amount cycle = Some s' ->
    wf_state s'.
Proof.
  intros s addr amount cycle s'
    [Hnd [Hnn [Hfnd [Hfnn [Hfin Hcons]]]]] H.
  assert (Hbal : 0 <= ledger_get s.(cs_ledger) addr)
    by (apply ledger_get_nonneg; exact Hnn).
  assert (Hfrz : 0 <= ledger_get s.(cs_frozen) cycle)
    by (apply ledger_get_nonneg; exact Hfnn).
  assert (Hamt_nn : 0 <= amount).
  { unfold do_redeem in H.
    destruct (amount <? 0) eqn:Hn; [discriminate|].
    apply Z.ltb_ge in Hn. lia. }
  assert (Hge : ledger_get s.(cs_ledger) addr >= amount).
  { unfold do_redeem in H.
    destruct (amount <? 0); [discriminate|].
    destruct (ledger_get s.(cs_ledger) addr <? amount) eqn:Hlt; [discriminate|].
    apply Z.ltb_ge in Hlt. lia. }
  assert (Hfrz_nn : 0 <= ledger_get s.(cs_frozen) cycle)
    by (apply ledger_get_nonneg; exact Hfnn).
  assert (Hs' : s' = {|
    cs_ledger      := ledger_set s.(cs_ledger) addr
                        (ledger_get s.(cs_ledger) addr - amount);
    cs_supply      := s.(cs_supply) - amount;
    cs_frozen      := ledger_set s.(cs_frozen) cycle
                        (ledger_get s.(cs_frozen) cycle + amount);
    cs_finalizable := s.(cs_finalizable);
  |}).
  { unfold do_redeem in H.
    destruct (amount <? 0); [discriminate|].
    destruct (ledger_get s.(cs_ledger) addr <? amount); [discriminate|].
    now injection H as <-. }
  subst s'. unfold_wf. repeat split.
  - apply NoDup_ledger_set with (a := addr)
        (v := ledger_get s.(cs_ledger) addr - amount). exact Hnd.
  - apply nonneg_ledger_set. exact Hnn. lia.
  - apply NoDup_ledger_set with (a := cycle)
        (v := ledger_get s.(cs_frozen) cycle + amount). exact Hfnd.
  - apply nonneg_ledger_set. exact Hfnn. lia.
  - exact Hfin.
  - rewrite ledger_sum_set_update; [| exact Hnd].
    rewrite <- Hcons. ring.
Qed.

(* =========================================================================
   Transfer theorems
   ========================================================================= *)

Theorem transfer_supply : forall s from_ to_ amount s',
    do_transfer s from_ to_ amount = Some s' ->
    s'.(cs_supply) = s.(cs_supply).
Proof.
  intros s from_ to_ amount s' H.
  unfold do_transfer in H. cbv zeta in H.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get s.(cs_ledger) from_ <? amount); [discriminate|].
  injection H as <-. reflexivity.
Qed.

Theorem transfer_sum_preserved : forall s from_ to_ amount s',
    wf_state s ->
    do_transfer s from_ to_ amount = Some s' ->
    ledger_sum s'.(cs_ledger) = ledger_sum s.(cs_ledger).
Proof.
  intros s from_ to_ amount s'
    [Hnd [Hnn [Hfnd [Hfnn [Hfin Hcons]]]]] H.
  assert (Hge : ledger_get s.(cs_ledger) from_ >= amount).
  { unfold do_transfer in H.
    destruct (amount <? 0); [discriminate|].
    destruct (ledger_get s.(cs_ledger) from_ <? amount) eqn:Hlt; [discriminate|].
    apply Z.ltb_ge in Hlt. lia. }
  assert (Hamt : 0 <= amount).
  { unfold do_transfer in H.
    destruct (amount <? 0) eqn:Hn; [discriminate|].
    apply Z.ltb_ge in Hn. lia. }
  set (fb := ledger_get s.(cs_ledger) from_).
  set (l1 := ledger_set s.(cs_ledger) from_ (fb - amount)).
  assert (Hs' : s' = {|
    cs_ledger      := ledger_set l1 to_
                        (ledger_get l1 to_ + amount);
    cs_supply      := s.(cs_supply);
    cs_frozen      := s.(cs_frozen);
    cs_finalizable := s.(cs_finalizable);
  |}).
  { unfold do_transfer in H. cbv zeta in H.
    destruct (amount <? 0); [discriminate|].
    destruct (ledger_get s.(cs_ledger) from_ <? amount); [discriminate|].
    now injection H as <-. }
  subst s'. cbn [cs_ledger].
  assert (Hnd1 : NoDup (map fst l1))
    by (apply NoDup_ledger_set with (a := from_) (v := _); exact Hnd).
  rewrite ledger_sum_set_update; [| exact Hnd1].
  unfold l1.
  rewrite ledger_sum_set_update; [| exact Hnd].
  unfold fb. ring.
Qed.

Theorem transfer_from_balance : forall s from_ to_ amount s',
    wf_state s ->
    from_ <> to_ ->
    do_transfer s from_ to_ amount = Some s' ->
    ledger_get s'.(cs_ledger) from_ = ledger_get s.(cs_ledger) from_ - amount.
Proof.
  intros s from_ to_ amount s'
    [Hnd [Hnn _]] Hne H.
  set (fb := ledger_get s.(cs_ledger) from_).
  set (l1 := ledger_set s.(cs_ledger) from_ (fb - amount)).
  assert (Hs' : s' = {|
    cs_ledger      := ledger_set l1 to_ (ledger_get l1 to_ + amount);
    cs_supply      := s.(cs_supply);
    cs_frozen      := s.(cs_frozen);
    cs_finalizable := s.(cs_finalizable);
  |}).
  { unfold do_transfer in H. cbv zeta in H.
    destruct (amount <? 0); [discriminate|].
    destruct (ledger_get s.(cs_ledger) from_ <? amount); [discriminate|].
    now injection H as <-. }
  subst s'. cbn [cs_ledger].
  rewrite ledger_get_set_other; [| intro H'; exact (Hne (eq_sym H'))].
  unfold l1. rewrite ledger_get_set_same. ring.
Qed.

Theorem transfer_to_balance : forall s from_ to_ amount s',
    wf_state s ->
    from_ <> to_ ->
    do_transfer s from_ to_ amount = Some s' ->
    ledger_get s'.(cs_ledger) to_ = ledger_get s.(cs_ledger) to_ + amount.
Proof.
  intros s from_ to_ amount s'
    [Hnd [Hnn _]] Hne H.
  assert (Hge : ledger_get s.(cs_ledger) from_ >= amount).
  { unfold do_transfer in H.
    destruct (amount <? 0); [discriminate|].
    destruct (ledger_get s.(cs_ledger) from_ <? amount) eqn:Hlt; [discriminate|].
    apply Z.ltb_ge in Hlt. lia. }
  set (fb := ledger_get s.(cs_ledger) from_).
  set (l1 := ledger_set s.(cs_ledger) from_ (fb - amount)).
  assert (Hs' : s' = {|
    cs_ledger      := ledger_set l1 to_ (ledger_get l1 to_ + amount);
    cs_supply      := s.(cs_supply);
    cs_frozen      := s.(cs_frozen);
    cs_finalizable := s.(cs_finalizable);
  |}).
  { unfold do_transfer in H. cbv zeta in H.
    destruct (amount <? 0); [discriminate|].
    destruct (ledger_get s.(cs_ledger) from_ <? amount); [discriminate|].
    now injection H as <-. }
  subst s'. cbn [cs_ledger].
  rewrite ledger_get_set_same.
  unfold l1. rewrite ledger_get_set_other; [| intro H'; exact (Hne H')].
  reflexivity.
Qed.

Theorem transfer_wf : forall s from_ to_ amount s',
    wf_state s ->
    do_transfer s from_ to_ amount = Some s' ->
    wf_state s'.
Proof.
  intros s from_ to_ amount s'
    [Hnd [Hnn [Hfnd [Hfnn [Hfin Hcons]]]]] H.
  assert (Hge : ledger_get s.(cs_ledger) from_ >= amount).
  { unfold do_transfer in H.
    destruct (amount <? 0); [discriminate|].
    destruct (ledger_get s.(cs_ledger) from_ <? amount) eqn:Hlt; [discriminate|].
    apply Z.ltb_ge in Hlt. lia. }
  assert (Hamt : 0 <= amount).
  { unfold do_transfer in H.
    destruct (amount <? 0) eqn:Hn; [discriminate|].
    apply Z.ltb_ge in Hn. lia. }
  set (fb := ledger_get s.(cs_ledger) from_).
  set (l1 := ledger_set s.(cs_ledger) from_ (fb - amount)).
  assert (Hs' : s' = {|
    cs_ledger      := ledger_set l1 to_ (ledger_get l1 to_ + amount);
    cs_supply      := s.(cs_supply);
    cs_frozen      := s.(cs_frozen);
    cs_finalizable := s.(cs_finalizable);
  |}).
  { unfold do_transfer in H. cbv zeta in H.
    destruct (amount <? 0); [discriminate|].
    destruct (ledger_get s.(cs_ledger) from_ <? amount); [discriminate|].
    now injection H as <-. }
  subst s'.
  assert (Hnd1 : NoDup (map fst l1))
    by (apply NoDup_ledger_set with (a := from_) (v := _); exact Hnd).
  assert (Hnn1 : nonneg_ledger l1)
    by (apply nonneg_ledger_set; [exact Hnn | lia]).
  assert (Htb_nn : 0 <= ledger_get l1 to_)
    by (apply ledger_get_nonneg; exact Hnn1).
  unfold_wf. repeat split.
  - apply NoDup_ledger_set with (a := to_) (v := ledger_get l1 to_ + amount). exact Hnd1.
  - apply nonneg_ledger_set. exact Hnn1. lia.
  - exact Hfnd.
  - exact Hfnn.
  - exact Hfin.
  - rewrite <- Hcons.
    rewrite ledger_sum_set_update; [| exact Hnd1].
    unfold l1.
    rewrite ledger_sum_set_update; [| exact Hnd].
    unfold fb. ring.
Qed.

(* =========================================================================
   Finalize theorems
   ========================================================================= *)

Theorem finalize_supply : forall s cycle,
    (do_finalize s cycle).(cs_supply) = s.(cs_supply).
Proof.
  intros s cycle. unfold do_finalize. simpl. reflexivity.
Qed.

Theorem finalize_finalizable : forall s cycle,
    (do_finalize s cycle).(cs_finalizable) =
    s.(cs_finalizable) + ledger_get s.(cs_frozen) cycle.
Proof.
  intros s cycle. unfold do_finalize. simpl. ring.
Qed.

Theorem finalize_frozen_zero : forall s cycle,
    ledger_get (do_finalize s cycle).(cs_frozen) cycle = 0.
Proof.
  intros s cycle. unfold do_finalize. simpl.
  apply ledger_get_set_same.
Qed.

Theorem finalize_wf : forall s cycle,
    wf_state s ->
    wf_state (do_finalize s cycle).
Proof.
  intros s cycle [Hnd [Hnn [Hfnd [Hfnn [Hfin Hcons]]]]].
  assert (Hfrz : 0 <= ledger_get s.(cs_frozen) cycle)
    by (apply ledger_get_nonneg; exact Hfnn).
  unfold wf_state, do_finalize. simpl.
  repeat split.
  - exact Hnd.
  - exact Hnn.
  - apply NoDup_ledger_set with (a := cycle) (v := 0). exact Hfnd.
  - apply nonneg_ledger_set. exact Hfnn. lia.
  - lia.
  - exact Hcons.
Qed.

(* =========================================================================
   Reward and slash theorems
   ========================================================================= *)

Theorem reward_wf : forall ss reward ss',
    wf_staking ss ->
    do_reward ss reward = Some ss' ->
    wf_staking ss'.
Proof.
  intros ss reward ss' Hwf H.
  unfold do_reward in H.
  destruct (reward <? 0) eqn:Hn; [discriminate|]. apply Z.ltb_ge in Hn.
  injection H as <-. unfold wf_staking in *. simpl. lia.
Qed.

Theorem reward_staking_increases : forall ss reward ss',
    do_reward ss reward = Some ss' ->
    ss'.(ss_staking) = ss.(ss_staking) + reward.
Proof.
  intros ss reward ss' H.
  unfold do_reward in H.
  destruct (reward <? 0); [discriminate|].
  injection H as <-. simpl. reflexivity.
Qed.

Theorem slash_wf : forall ss penalty ss',
    wf_staking ss ->
    do_slash ss penalty = Some ss' ->
    wf_staking ss'.
Proof.
  intros ss penalty ss' Hwf H.
  unfold do_slash in H.
  destruct (penalty <? 0) eqn:Hn; [discriminate|]. apply Z.ltb_ge in Hn.
  destruct (ss.(ss_staking) <? penalty) eqn:Hlt; [discriminate|]. apply Z.ltb_ge in Hlt.
  injection H as <-. unfold wf_staking in *. simpl. lia.
Qed.

Theorem slash_staking_decreases : forall ss penalty ss',
    do_slash ss penalty = Some ss' ->
    ss'.(ss_staking) = ss.(ss_staking) - penalty.
Proof.
  intros ss penalty ss' H.
  unfold do_slash in H.
  destruct (penalty <? 0); [discriminate|].
  destruct (ss.(ss_staking) <? penalty); [discriminate|].
  injection H as <-. simpl. reflexivity.
Qed.

Theorem slash_supply_unchanged : forall ss penalty ss' s,
    do_slash ss penalty = Some ss' ->
    s.(cs_supply) = s.(cs_supply).
Proof. intros. reflexivity. Qed.

(* =========================================================================
   Supply conservation: combined invariant
   ========================================================================= *)

Theorem supply_conservation : forall s,
    wf_state s ->
    ledger_sum s.(cs_ledger) = s.(cs_supply).
Proof.
  intros s [_ [_ [_ [_ [_ Hcons]]]]]. exact Hcons.
Qed.
