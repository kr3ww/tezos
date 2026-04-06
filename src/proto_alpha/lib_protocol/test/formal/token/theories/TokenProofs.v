(** TokenProofs — Conservation and well_formed preservation.

    For each operation (mint, burn, move, transfer, transfer_n), we prove:
    1. Conservation is preserved.
    2. well_formed is preserved (given non-negative amount).

    Also proves:
    - [invariant]: combined invariant and its closure from [empty_state].
    - [no_overflow]: preservation of an upper bound on [total_supply].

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

(* =========================================================================
   Combined invariant
   ========================================================================= *)

Definition invariant (st : token_state) : Prop :=
  conservation st /\ well_formed st.

(** The empty state satisfies both invariants; the chain is self-contained. *)
Theorem invariant_empty : invariant empty_state.
Proof.
  split.
  - unfold conservation, empty_state, ledger_sum. reflexivity.
  - repeat split.
    + intros a v Hin. simpl in Hin. contradiction.
    + simpl. constructor.
    + simpl. lia.
Qed.

(** Any successful transfer preserves [invariant]. *)
Theorem invariant_preserved : forall st g r amount st',
    0 <= amount ->
    invariant st ->
    transfer st g r amount = inr st' ->
    invariant st'.
Proof.
  intros st g r amount st' Hge [Hcons Hwf] Ht.
  split.
  - exact (transfer_preserves_conservation st g r amount st' Hcons Hwf Ht).
  - exact (transfer_preserves_well_formed st g r amount st' Hcons Hwf Hge Ht).
Qed.

(* =========================================================================
   do_spend / do_credit helpers
   ========================================================================= *)

Lemma spend_sum_decreases : forall st c amount st',
    well_formed st ->
    do_spend st c amount = inr st' ->
    ledger_sum st'.(balances) = ledger_sum st.(balances) - amount /\
    st'.(total_supply) = st.(total_supply).
Proof.
  intros st c amount st' [_ [Hnd _]] Hspend.
  unfold do_spend in Hspend.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get st.(balances) c <? amount); [discriminate|].
  injection Hspend as Hspend. subst.
  unfold conservation. cbn [balances total_supply].
  split.
  - rewrite ledger_sum_set_update
      with (v_old := ledger_get st.(balances) c); [lia | reflexivity | exact Hnd].
  - reflexivity.
Qed.

Lemma spend_preserves_well_formed : forall st c amount st',
    well_formed st ->
    0 <= amount ->
    do_spend st c amount = inr st' ->
    well_formed st'.
Proof.
  intros st c amount st' [Hnn [Hnd Hts]] Hge Hspend.
  unfold do_spend in Hspend.
  destruct (amount <? 0) eqn:H; [apply Z.ltb_lt in H; lia|].
  destruct (ledger_get st.(balances) c <? amount) eqn:Hlt; [discriminate|].
  apply Z.ltb_ge in Hlt.
  injection Hspend as Hspend. subst.
  repeat split.
  - apply nonneg_ledger_set; [exact Hnn|].
    exact (proj2 (Z.sub_nonneg _ _) Hlt).
  - apply NoDup_ledger_set. exact Hnd.
  - exact Hts.
Qed.

Lemma credit_sum_increases : forall st c amount st',
    well_formed st ->
    do_credit st c amount = inr st' ->
    ledger_sum st'.(balances) = ledger_sum st.(balances) + amount /\
    st'.(total_supply) = st.(total_supply).
Proof.
  intros st c amount st' [_ [Hnd _]] Hcredit.
  unfold do_credit in Hcredit.
  destruct (amount <? 0); [discriminate|].
  injection Hcredit as Hcredit. subst.
  unfold conservation. cbn [balances total_supply].
  split.
  - rewrite ledger_sum_set_update
      with (v_old := ledger_get st.(balances) c); [lia | reflexivity | exact Hnd].
  - reflexivity.
Qed.

Lemma credit_preserves_well_formed : forall st c amount st',
    well_formed st ->
    0 <= amount ->
    do_credit st c amount = inr st' ->
    well_formed st'.
Proof.
  intros st c amount st' [Hnn [Hnd Hts]] Hge Hcredit.
  unfold do_credit in Hcredit.
  destruct (amount <? 0) eqn:H; [apply Z.ltb_lt in H; lia|].
  injection Hcredit as Hcredit. subst.
  repeat split.
  - apply nonneg_ledger_set; [exact Hnn|].
    apply Z.add_nonneg_nonneg; [apply ledger_get_nonneg; exact Hnn | exact Hge].
  - apply NoDup_ledger_set. exact Hnd.
  - exact Hts.
Qed.

(* =========================================================================
   spend_fold invariant
   ========================================================================= *)

Lemma spend_fold_inv : forall givers st st' total,
    well_formed st ->
    spend_fold st givers = inr (st', total) ->
    ledger_sum st'.(balances) = ledger_sum st.(balances) - total /\
    st'.(total_supply) = st.(total_supply) /\
    0 <= total /\
    well_formed st'.
Proof.
  induction givers as [| [c amt] rest IH].
  - intros st st' total Hwf Hfold.
    simpl in Hfold. unfold tok_ok in Hfold.
    assert (Hst : st = st') by congruence.
    assert (Htot : (0 : Z) = total) by congruence.
    subst st'. subst total.
    refine (conj _ (conj _ (conj _ _))).
    + lia.
    + reflexivity.
    + lia.
    + exact Hwf.
  - intros st st' total Hwf Hfold.
    simpl in Hfold.
    destruct (do_spend st c amt) as [e | st1] eqn:Hspend; simpl in Hfold.
    + discriminate.
    + destruct (spend_fold st1 rest) as [e | [st2 total2]] eqn:Hrest; simpl in Hfold.
      * discriminate.
      * unfold tok_ok in Hfold.
        assert (Hst : st2 = st') by congruence.
        assert (Htot : amt + total2 = total) by congruence.
        subst st'. subst total.
        assert (Hamt : 0 <= amt).
        { unfold do_spend in Hspend.
          destruct (amt <? 0) eqn:Hneg; [discriminate|].
          apply Z.ltb_ge in Hneg. lia. }
        assert (Hwf1 : well_formed st1)
          by (apply spend_preserves_well_formed with (st := st) (c := c) (amount := amt);
              assumption).
        destruct (IH st1 st2 total2 Hwf1 Hrest) as [Hsum2 [Hts2 [Htot2 Hwf2]]].
        destruct (spend_sum_decreases st c amt st1 Hwf Hspend) as [Hls1 Hts1].
        refine (conj _ (conj _ (conj _ _))).
        -- lia.
        -- lia.
        -- lia.
        -- exact Hwf2.
Qed.

(* =========================================================================
   do_transfer_n theorems
   ========================================================================= *)

Theorem transfer_n_preserves_conservation : forall st givers receiver st',
    conservation st ->
    well_formed st ->
    do_transfer_n st givers receiver = inr st' ->
    conservation st'.
Proof.
  intros st givers receiver st' Hcons Hwf Htn.
  unfold do_transfer_n in Htn.
  destruct (filter (fun p => negb (Z.eqb (snd p) 0)) givers)
    as [| hd rest] eqn:Hg.
  - simpl in Htn. injection Htn as Htn. subst. exact Hcons.
  - cbv zeta in Htn.
    remember (spend_fold st (hd :: rest)) as sf eqn:Hsf. symmetry in Hsf.
    cbn iota in Htn.
    destruct sf as [e | [st1 total]].
    + cbn [tok_bind] in Htn. discriminate.
    + cbn [tok_bind] in Htn.
      (* Htn : do_credit st1 receiver total = inr st' *)
      (* Hsf : spend_fold st (hd :: rest) = inr (st1, total) *)
      destruct (spend_fold_inv (hd :: rest) st st1 total Hwf Hsf)
        as [Hsum1 [Hts1 [_ Hwf1]]].
      destruct (credit_sum_increases st1 receiver total st' Hwf1 Htn)
        as [Hsum2 Hts2].
      unfold conservation. rewrite Hsum2. rewrite Hts2. rewrite Hts1.
      unfold conservation in Hcons. lia.
Qed.

Theorem transfer_n_preserves_well_formed : forall st givers receiver st',
    well_formed st ->
    do_transfer_n st givers receiver = inr st' ->
    well_formed st'.
Proof.
  intros st givers receiver st' Hwf Htn.
  unfold do_transfer_n in Htn.
  destruct (filter (fun p => negb (Z.eqb (snd p) 0)) givers)
    as [| hd rest] eqn:Hg.
  - simpl in Htn. injection Htn as Htn. subst. exact Hwf.
  - cbv zeta in Htn.
    remember (spend_fold st (hd :: rest)) as sf eqn:Hsf. symmetry in Hsf.
    cbn iota in Htn.
    destruct sf as [e | [st1 total]].
    + cbn [tok_bind] in Htn. discriminate.
    + cbn [tok_bind] in Htn.
      destruct (spend_fold_inv (hd :: rest) st st1 total Hwf Hsf)
        as [_ [_ [Htot Hwf1]]].
      exact (credit_preserves_well_formed st1 receiver total st' Hwf1 Htot Htn).
Qed.

(* =========================================================================
   Z → int overflow guard
   ========================================================================= *)

(** [no_overflow st] holds when [total_supply] fits in a 63-bit OCaml int.
    Extraction is faithful to the model exactly when this bound holds. *)
Definition no_overflow (st : token_state) : Prop :=
  st.(total_supply) <= 2^62.

Theorem mint_preserves_no_overflow : forall st c amount st',
    no_overflow st ->
    st.(total_supply) + amount <= 2^62 ->
    do_mint st c amount = inr st' ->
    no_overflow st'.
Proof.
  intros st c amount st' Hov Hroom Hmint.
  unfold do_mint in Hmint.
  destruct (amount <? 0); [discriminate|].
  injection Hmint as Hmint. subst.
  unfold no_overflow. simpl. lia.
Qed.

Theorem burn_preserves_no_overflow : forall st c amount st',
    no_overflow st ->
    do_burn st c amount = inr st' ->
    no_overflow st'.
Proof.
  intros st c amount st' Hov Hburn.
  unfold do_burn in Hburn.
  destruct (amount <? 0) eqn:Hneg; [discriminate|].
  apply Z.ltb_ge in Hneg.
  destruct (ledger_get st.(balances) c <? amount); [discriminate|].
  injection Hburn as Hburn. subst.
  unfold no_overflow in *. simpl. lia.
Qed.

Theorem move_preserves_no_overflow : forall st src dst amount st',
    no_overflow st ->
    do_move st src dst amount = inr st' ->
    no_overflow st'.
Proof.
  intros st src dst amount st' Hov Hmove.
  unfold do_move in Hmove.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get st.(balances) src <? amount); [discriminate|].
  injection Hmove as Hmove. subst.
  unfold no_overflow. simpl. exact Hov.
Qed.

Theorem transfer_preserves_no_overflow : forall st g r amount st',
    no_overflow st ->
    (match g with
     | GiverSource => st.(total_supply) + amount <= 2^62
     | GiverContainer _ => True
     end) ->
    transfer st g r amount = inr st' ->
    no_overflow st'.
Proof.
  intros st g r amount st' Hov Hroom Ht.
  unfold transfer in Ht.
  destruct g, r.
  - destruct (amount <? 0); [discriminate|].
    injection Ht as Ht. subst. exact Hov.
  - exact (mint_preserves_no_overflow st c amount st' Hov Hroom Ht).
  - exact (burn_preserves_no_overflow st c amount st' Hov Ht).
  - exact (move_preserves_no_overflow st c c0 amount st' Hov Ht).
Qed.
