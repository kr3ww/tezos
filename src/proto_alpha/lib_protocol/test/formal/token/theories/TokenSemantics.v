(** TokenSemantics — Semantic properties of token operations.

    These theorems explain *what* each operation does to the state:
    - Mint increases total_supply by exactly [amount]
    - Burn decreases total_supply by exactly [amount]
    - Move preserves total_supply
    - Each operation correctly updates the relevant container balance(s)
*)

From TokenSpec Require Import TokenTypes.
From Stdlib Require Import ZArith List Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   Mint semantics
   ========================================================================= *)

Theorem mint_increases_supply : forall st c amount st',
    do_mint st c amount = inr st' ->
    st'.(total_supply) = st.(total_supply) + amount.
Proof.
  intros st c amount st' Hmint.
  unfold do_mint in Hmint.
  destruct (amount <? 0); [discriminate|].
  injection Hmint as Hmint. subst. reflexivity.
Qed.

Theorem mint_credits_receiver : forall st c amount st',
    do_mint st c amount = inr st' ->
    ledger_get st'.(balances) c = ledger_get st.(balances) c + amount.
Proof.
  intros st c amount st' Hmint.
  unfold do_mint in Hmint.
  destruct (amount <? 0); [discriminate|].
  injection Hmint as Hmint. subst. simpl.
  apply ledger_get_set_same.
Qed.

Theorem mint_preserves_other_balances : forall st c other amount st',
    c <> other ->
    do_mint st c amount = inr st' ->
    ledger_get st'.(balances) other = ledger_get st.(balances) other.
Proof.
  intros st c other amount st' Hne Hmint.
  unfold do_mint in Hmint.
  destruct (amount <? 0); [discriminate|].
  injection Hmint as Hmint. subst. simpl.
  apply ledger_get_set_other. exact Hne.
Qed.

(* =========================================================================
   Burn semantics
   ========================================================================= *)

Theorem burn_decreases_supply : forall st c amount st',
    do_burn st c amount = inr st' ->
    st'.(total_supply) = st.(total_supply) - amount.
Proof.
  intros st c amount st' Hburn.
  unfold do_burn in Hburn.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get st.(balances) c <? amount); [discriminate|].
  injection Hburn as Hburn. subst. reflexivity.
Qed.

Theorem burn_debits_sender : forall st c amount st',
    do_burn st c amount = inr st' ->
    ledger_get st'.(balances) c = ledger_get st.(balances) c - amount.
Proof.
  intros st c amount st' Hburn.
  unfold do_burn in Hburn.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get st.(balances) c <? amount); [discriminate|].
  injection Hburn as Hburn. subst. simpl.
  apply ledger_get_set_same.
Qed.

Theorem burn_preserves_other_balances : forall st c other amount st',
    c <> other ->
    do_burn st c amount = inr st' ->
    ledger_get st'.(balances) other = ledger_get st.(balances) other.
Proof.
  intros st c other amount st' Hne Hburn.
  unfold do_burn in Hburn.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get st.(balances) c <? amount); [discriminate|].
  injection Hburn as Hburn. subst. simpl.
  apply ledger_get_set_other. exact Hne.
Qed.

Theorem burn_fails_insufficient : forall st c amount,
    ledger_get st.(balances) c < amount ->
    0 <= amount ->
    exists e, do_burn st c amount = inl e.
Proof.
  intros st c amount Hlt Hnn.
  unfold do_burn.
  destruct (amount <? 0) eqn:Hneg.
  - apply Z.ltb_lt in Hneg. lia.
  - destruct (ledger_get st.(balances) c <? amount) eqn:Hlt'.
    + eexists. reflexivity.
    + apply Z.ltb_ge in Hlt'. lia.
Qed.

(* =========================================================================
   Move semantics
   ========================================================================= *)

Theorem move_preserves_supply : forall st src dst amount st',
    do_move st src dst amount = inr st' ->
    st'.(total_supply) = st.(total_supply).
Proof.
  intros st src dst amount st' Hmove.
  unfold do_move in Hmove.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get st.(balances) src <? amount); [discriminate|].
  injection Hmove as Hmove. subst. reflexivity.
Qed.

Theorem move_debits_sender : forall st src dst amount st',
    src <> dst ->
    do_move st src dst amount = inr st' ->
    ledger_get st'.(balances) src = ledger_get st.(balances) src - amount.
Proof.
  intros st src dst amount st' Hne Hmove.
  unfold do_move in Hmove.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get st.(balances) src <? amount); [discriminate|].
  injection Hmove as Hmove. subst.
  change (ledger_get
    (ledger_set
      (ledger_set st.(balances) src (ledger_get st.(balances) src - amount))
      dst
      (ledger_get (ledger_set st.(balances) src (ledger_get st.(balances) src - amount)) dst
       + amount))
    src = ledger_get st.(balances) src - amount).
  rewrite ledger_get_set_other.
  - apply ledger_get_set_same.
  - intro Heq. apply Hne. symmetry. exact Heq.
Qed.

Theorem move_credits_receiver : forall st src dst amount st',
    src <> dst ->
    do_move st src dst amount = inr st' ->
    ledger_get st'.(balances) dst = ledger_get st.(balances) dst + amount.
Proof.
  intros st src dst amount st' Hne Hmove.
  unfold do_move in Hmove.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get st.(balances) src <? amount); [discriminate|].
  injection Hmove as Hmove. subst.
  change (ledger_get
    (ledger_set
      (ledger_set st.(balances) src (ledger_get st.(balances) src - amount))
      dst
      (ledger_get (ledger_set st.(balances) src (ledger_get st.(balances) src - amount)) dst
       + amount))
    dst = ledger_get st.(balances) dst + amount).
  rewrite ledger_get_set_same.
  rewrite ledger_get_set_other; [reflexivity | exact Hne].
Qed.

Theorem move_fails_insufficient : forall st src dst amount,
    ledger_get st.(balances) src < amount ->
    0 <= amount ->
    exists e, do_move st src dst amount = inl e.
Proof.
  intros st src dst amount Hlt Hnn.
  unfold do_move.
  destruct (amount <? 0) eqn:Hneg.
  - apply Z.ltb_lt in Hneg. lia.
  - destruct (ledger_get st.(balances) src <? amount) eqn:Hlt'.
    + eexists. reflexivity.
    + apply Z.ltb_ge in Hlt'. lia.
Qed.

(* =========================================================================
   Transfer: net effect on total_supply
   ========================================================================= *)

Theorem transfer_mint_increases_supply : forall st c amount st',
    transfer st GiverSource (ReceiverContainer c) amount = inr st' ->
    st'.(total_supply) = st.(total_supply) + amount.
Proof.
  intros st c amount st' H.
  unfold transfer in H. eapply mint_increases_supply. exact H.
Qed.

Theorem transfer_burn_decreases_supply : forall st c amount st',
    transfer st (GiverContainer c) ReceiverSink amount = inr st' ->
    st'.(total_supply) = st.(total_supply) - amount.
Proof.
  intros st c amount st' H.
  unfold transfer in H. eapply burn_decreases_supply. exact H.
Qed.

Theorem transfer_move_preserves_supply : forall st src dst amount st',
    transfer st (GiverContainer src) (ReceiverContainer dst) amount = inr st' ->
    st'.(total_supply) = st.(total_supply).
Proof.
  intros st src dst amount st' H.
  unfold transfer in H. eapply move_preserves_supply. exact H.
Qed.
