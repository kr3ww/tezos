(** TokenProofs — Conservation and well_formed preservation.

    For each operation (mint, burn, move, transfer), we prove:
    1. Conservation is preserved.
    2. well_formed is preserved (given non-negative amount).

    Zero Admitted.
*)

From TokenSpec Require Import TokenTypes.
From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   Mint
   ========================================================================= *)

Theorem mint_preserves_conservation : forall st c amount st',
    conservation st ->
    well_formed st ->
    do_mint st c amount = inr st' ->
    conservation st'.
Proof.
  intros st c amount st' Hcons [_ [Hnd _]] Hmint.
  unfold do_mint in Hmint.
  destruct (amount <? 0); [discriminate|].
  injection Hmint as Hmint. subst.
  unfold conservation. cbn [balances total_supply].
  rewrite ledger_sum_set_update with (v_old := ledger_get st.(balances) c).
  - unfold conservation in Hcons. lia.
  - reflexivity.
  - exact Hnd.
Qed.

Theorem mint_preserves_well_formed : forall st c amount st',
    well_formed st ->
    0 <= amount ->
    do_mint st c amount = inr st' ->
    well_formed st'.
Proof.
  intros st c amount st' [Hnn [Hnd Hts]] Hge Hmint.
  unfold do_mint in Hmint.
  destruct (amount <? 0) eqn:H; [apply Z.ltb_lt in H; lia|].
  injection Hmint as Hmint. subst.
  unfold well_formed. cbn [balances total_supply].
  repeat split.
  - apply nonneg_ledger_set; [exact Hnn|].
    apply Z.add_nonneg_nonneg; [apply ledger_get_nonneg; exact Hnn | exact Hge].
  - apply NoDup_ledger_set. exact Hnd.
  - lia.
Qed.

(* =========================================================================
   Burn
   ========================================================================= *)

Theorem burn_preserves_conservation : forall st c amount st',
    conservation st ->
    well_formed st ->
    do_burn st c amount = inr st' ->
    conservation st'.
Proof.
  intros st c amount st' Hcons [_ [Hnd _]] Hburn.
  unfold do_burn in Hburn.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get st.(balances) c <? amount); [discriminate|].
  injection Hburn as Hburn. subst.
  unfold conservation. cbn [balances total_supply].
  rewrite ledger_sum_set_update with (v_old := ledger_get st.(balances) c).
  - unfold conservation in Hcons. lia.
  - reflexivity.
  - exact Hnd.
Qed.

Theorem burn_preserves_well_formed : forall st c amount st',
    conservation st ->
    well_formed st ->
    0 <= amount ->
    do_burn st c amount = inr st' ->
    well_formed st'.
Proof.
  intros st c amount st' Hcons [Hnn [Hnd Hts]] Hge Hburn.
  unfold do_burn in Hburn.
  destruct (amount <? 0) eqn:H; [apply Z.ltb_lt in H; lia|].
  destruct (ledger_get st.(balances) c <? amount) eqn:Hlt; [discriminate|].
  apply Z.ltb_ge in Hlt.
  injection Hburn as Hburn. subst.
  unfold well_formed. cbn [balances total_supply].
  assert (Hts' : 0 <= st.(total_supply) - amount).
  { assert (Hle : ledger_get st.(balances) c <= ledger_sum st.(balances))
      by (apply ledger_get_le_sum; assumption).
    unfold conservation in Hcons. lia. }
  repeat split.
  - apply nonneg_ledger_set; [exact Hnn|].
    exact (proj2 (Z.sub_nonneg _ _) Hlt).
  - apply NoDup_ledger_set. exact Hnd.
  - exact Hts'.
Qed.

(* =========================================================================
   Move
   ========================================================================= *)

(** The balances after move: two consecutive ledger_set calls.
    We compute the ledger_sum via two applications of ledger_sum_set_update. *)

Lemma ledger_sum_double_set : forall l src dst amount,
    src <> dst ->
    NoDup (map fst l) ->
    amount <= ledger_get l src ->
    ledger_sum
      (ledger_set
         (ledger_set l src (ledger_get l src - amount))
         dst (ledger_get (ledger_set l src (ledger_get l src - amount)) dst + amount))
    = ledger_sum l.
Proof.
  intros l src dst amount Hne Hnd Hge.
  set (l1 := ledger_set l src (ledger_get l src - amount)).
  set (v_dst := ledger_get l1 dst).
  assert (Hnd1 : NoDup (map fst l1)).
  { apply NoDup_ledger_set. exact Hnd. }
  rewrite ledger_sum_set_update
    with (v_old := v_dst) (v_new := v_dst + amount)
    (l := l1); [| reflexivity | exact Hnd1].
  unfold l1.
  rewrite ledger_sum_set_update
    with (v_old := ledger_get l src) (v_new := ledger_get l src - amount)
    (l := l); [| reflexivity | exact Hnd].
  unfold v_dst, l1.
  rewrite ledger_get_set_other; [lia | exact Hne].
Qed.

Theorem move_preserves_conservation : forall st src dst amount st',
    conservation st ->
    well_formed st ->
    do_move st src dst amount = inr st' ->
    conservation st'.
Proof.
  intros st src dst amount st' Hcons [_ [Hnd _]] Hmove.
  unfold do_move in Hmove.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get st.(balances) src <? amount) eqn:Hlt; [discriminate|].
  apply Z.ltb_ge in Hlt.
  injection Hmove as Hmove. subst.
  unfold conservation.
  (* Reduce record projections and let-bindings explicitly *)
  set (src_bal := ledger_get st.(balances) src).
  set (l1 := ledger_set st.(balances) src (src_bal - amount)).
  set (dst1 := ledger_get l1 dst).
  change (ledger_sum (ledger_set l1 dst (dst1 + amount)) = st.(total_supply)).
  destruct (Z.eq_dec src dst) as [Heq | Hne].
  - subst. (* src = dst: both sets on the same key cancel *)
    unfold dst1, l1. rewrite ledger_get_set_same.
    (* Goal: ledger_sum (ledger_set (ledger_set st.(balances) dst (src_bal - amount)) dst (src_bal - amount + amount)) = st.(total_supply) *)
    rewrite Z.sub_add.
    (* Goal: ledger_sum (ledger_set (ledger_set st.(balances) dst (src_bal - amount)) dst src_bal) = st.(total_supply) *)
    rewrite ledger_set_twice.
    (* Goal: ledger_sum (ledger_set st.(balances) dst src_bal) = st.(total_supply) *)
    rewrite ledger_sum_set_update
      with (v_old := src_bal); [| unfold src_bal; reflexivity | exact Hnd].
    unfold conservation in Hcons. unfold src_bal. lia.
  - (* src <> dst: use the double-set lemma *)
    unfold dst1, l1, src_bal.
    rewrite (ledger_sum_double_set _ src dst amount Hne Hnd Hlt).
    unfold conservation in Hcons. exact Hcons.
Qed.

Theorem move_preserves_well_formed : forall st src dst amount st',
    well_formed st ->
    0 <= amount ->
    do_move st src dst amount = inr st' ->
    well_formed st'.
Proof.
  intros st src dst amount st' [Hnn [Hnd Hts]] Hge Hmove.
  unfold do_move in Hmove.
  destruct (amount <? 0) eqn:H; [apply Z.ltb_lt in H; lia|].
  destruct (ledger_get st.(balances) src <? amount) eqn:Hlt; [discriminate|].
  apply Z.ltb_ge in Hlt.
  injection Hmove as Hmove. subst.
  set (src_bal := ledger_get st.(balances) src).
  set (l1 := ledger_set st.(balances) src (src_bal - amount)).
  set (dst1 := ledger_get l1 dst).
  unfold well_formed.
  change ((forall a v, In (a, v) (ledger_set l1 dst (dst1 + amount)) -> 0 <= v) /\
          NoDup (map fst (ledger_set l1 dst (dst1 + amount))) /\
          0 <= st.(total_supply)).
  assert (Hnd1 : NoDup (map fst l1)).
  { apply NoDup_ledger_set. exact Hnd. }
  assert (Hnn1 : forall k w, In (k, w) l1 -> 0 <= w).
  { apply nonneg_ledger_set; [exact Hnn|].
    exact (proj2 (Z.sub_nonneg _ _) Hlt). }
  repeat split.
  - apply nonneg_ledger_set; [exact Hnn1|].
    apply Z.add_nonneg_nonneg; [apply ledger_get_nonneg; exact Hnn1 | exact Hge].
  - apply NoDup_ledger_set. exact Hnd1.
  - exact Hts.
Qed.

(* =========================================================================
   Transfer: unified proofs
   ========================================================================= *)

Theorem transfer_preserves_conservation : forall st g r amount st',
    conservation st ->
    well_formed st ->
    transfer st g r amount = inr st' ->
    conservation st'.
Proof.
  intros st g r amount st' Hcons Hwf Ht.
  unfold transfer in Ht.
  destruct g, r.
  - destruct (amount <? 0); [discriminate|].
    injection Ht as Ht. subst. exact Hcons.
  - eapply mint_preserves_conservation; eassumption.
  - eapply burn_preserves_conservation; eassumption.
  - eapply move_preserves_conservation; eassumption.
Qed.

Theorem transfer_preserves_well_formed : forall st g r amount st',
    conservation st ->
    well_formed st ->
    0 <= amount ->
    transfer st g r amount = inr st' ->
    well_formed st'.
Proof.
  intros st g r amount st' Hcons Hwf Hge Ht.
  unfold transfer in Ht.
  destruct g, r.
  - destruct (amount <? 0) eqn:H; [apply Z.ltb_lt in H; lia|].
    injection Ht as Ht. subst. exact Hwf.
  - eapply mint_preserves_well_formed; eassumption.
  - eapply burn_preserves_well_formed; eassumption.
  - eapply move_preserves_well_formed; eassumption.
Qed.
