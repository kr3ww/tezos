(** CLSTProofs — Formal proofs of invariant preservation.

    Theorems:
    1. deposit_preserves_conservation
    2. redeem_preserves_conservation
    3. transfer_preserves_conservation
    4. transfer_preserves_total_supply
    5. deposit_balance_delta
    6. redeem_balance_delta
    7. all_ops_preserve_nonneg *)

From Stdlib Require Import ZArith List Lia Bool.
From Stdlib Require Import FMapList OrderedTypeEx FMapFacts.
From CLSTSpec Require Import CLSTTypes CLSTContract CLSTInvariants.
Import ListNotations.

Open Scope Z_scope.

(** ================================================================= *)
(** Theorem 1: Deposit preserves conservation *)
(** ================================================================= *)

Theorem deposit_preserves_conservation :
  forall sender tez_amount st st',
    conservation st ->
    execute_deposit sender tez_amount st = inl st' ->
    conservation st'.
Proof.
  intros sender tez_amount st st' Hcons Hexec.
  unfold execute_deposit in Hexec.
  destruct (tez_amount <=? 0) eqn:Hle; [discriminate|].
  injection Hexec as Hst'. subst st'. simpl.
  unfold conservation in *. simpl in *.
  rewrite ledger_sum_add.
  lia.
Qed.

(** ================================================================= *)
(** Theorem 2: Redeem preserves conservation *)
(** ================================================================= *)

Theorem redeem_preserves_conservation :
  forall sender redeem_amt attached_tez st st',
    conservation st ->
    execute_redeem sender redeem_amt attached_tez st = inl st' ->
    conservation st'.
Proof.
  intros sender redeem_amt attached_tez st st' Hcons Hexec.
  unfold execute_redeem in Hexec.
  destruct (negb (attached_tez =? 0)) eqn:H1; [discriminate|].
  destruct (redeem_amt <=? 0) eqn:H2; [discriminate|].
  destruct (redeem_amt >? int64_max) eqn:H3; [discriminate|].
  destruct (get_balance sender (st_ledger st) <? redeem_amt) eqn:H4; [discriminate|].
  injection Hexec as Hst'. subst st'. simpl.
  unfold conservation in *. simpl in *.
  rewrite ledger_sum_add.
  lia.
Qed.

(** ================================================================= *)
(** Theorem 3: Single transfer preserves conservation *)
(** ================================================================= *)

(** First we show that execute_one_transfer preserves total_supply. *)
Lemma execute_one_transfer_preserves_supply :
  forall sender from_ dest st st',
    execute_one_transfer sender from_ dest st = inl st' ->
    st_total_supply st' = st_total_supply st.
Proof.
  intros sender from_ dest st st' Hexec.
  unfold execute_one_transfer in Hexec.
  destruct (negb (Nat.eqb (txd_token_id dest) clst_token_id)) eqn:H1; [discriminate|].
  destruct (negb (Nat.eqb from_ sender)) eqn:H2; [discriminate|].
  destruct (get_balance from_ (st_ledger st) <? txd_amount dest) eqn:H3; [discriminate|].
  injection Hexec as Hst'. subst st'. simpl. reflexivity.
Qed.

Lemma execute_txs_preserves_supply :
  forall sender from_ dests st st',
    execute_txs sender from_ dests st = inl st' ->
    st_total_supply st' = st_total_supply st.
Proof.
  intros sender from_ dests.
  induction dests as [|d rest IH]; intros st st' Hexec; simpl in Hexec.
  - injection Hexec as Hst'. subst. reflexivity.
  - destruct (execute_one_transfer sender from_ d st) as [st_mid|e] eqn:Hone.
    + apply IH in Hexec.
      rewrite Hexec.
      apply execute_one_transfer_preserves_supply in Hone.
      exact Hone.
    + simpl in Hexec. discriminate.
Qed.

Lemma execute_items_preserves_supply :
  forall sender items st st',
    execute_items sender items st = inl st' ->
    st_total_supply st' = st_total_supply st.
Proof.
  intros sender items.
  induction items as [|it rest IH]; intros st st' Hexec; simpl in Hexec.
  - injection Hexec as Hst'. subst. reflexivity.
  - destruct (execute_txs sender (txi_from it) (txi_txs it) st) as [st_mid|e] eqn:Htxs.
    + apply IH in Hexec.
      rewrite Hexec.
      apply execute_txs_preserves_supply in Htxs.
      exact Htxs.
    + simpl in Hexec. discriminate.
Qed.

(** ================================================================= *)
(** Theorem 4: Transfer batch preserves total_supply *)
(** ================================================================= *)

Theorem transfer_preserves_total_supply :
  forall sender batch attached_tez st st',
    execute_transfer_batch sender batch attached_tez st = inl st' ->
    st_total_supply st' = st_total_supply st.
Proof.
  intros sender batch attached_tez st st' Hexec.
  unfold execute_transfer_batch in Hexec.
  destruct (negb (attached_tez =? 0)) eqn:H1; [discriminate|].
  apply execute_items_preserves_supply in Hexec. exact Hexec.
Qed.

(** ================================================================= *)
(** Theorem 3 (full): Transfer preserves conservation *)
(** ================================================================= *)

(** We prove conservation for single transfers first, then lift. *)

Lemma execute_one_transfer_preserves_conservation :
  forall sender from_ dest st st',
    conservation st ->
    execute_one_transfer sender from_ dest st = inl st' ->
    conservation st'.
Proof.
  intros sender from_ dest st st' Hcons Hexec.
  unfold execute_one_transfer in Hexec.
  destruct (negb (Nat.eqb (txd_token_id dest) clst_token_id)) eqn:H1; [discriminate|].
  destruct (negb (Nat.eqb from_ sender)) eqn:H2; [discriminate|].
  destruct (get_balance from_ (st_ledger st) <? txd_amount dest) eqn:H3; [discriminate|].
  injection Hexec as Hst'. subst st'.
  unfold conservation in *. simpl in *.
  (* ledger2 = add to_ (get_balance to_ ledger1 + amt) ledger1
     ledger1 = add from_ (get_balance from_ ledger - amt) ledger
     ledger_sum ledger2 = ledger_sum ledger1 - get_balance to_ ledger1 + (get_balance to_ ledger1 + amt)
                        = ledger_sum ledger1 + amt
     ledger_sum ledger1 = ledger_sum ledger - get_balance from_ ledger + (get_balance from_ ledger - amt)
                        = ledger_sum ledger - amt
     So ledger_sum ledger2 = ledger_sum ledger. *)
  rewrite ledger_sum_add.
  rewrite ledger_sum_add.
  lia.
Qed.

Lemma execute_txs_preserves_conservation :
  forall sender from_ dests st st',
    conservation st ->
    execute_txs sender from_ dests st = inl st' ->
    conservation st'.
Proof.
  intros sender from_ dests.
  induction dests as [|d rest IH]; intros st st' Hcons Hexec; simpl in Hexec.
  - injection Hexec as Hst'. subst. exact Hcons.
  - destruct (execute_one_transfer sender from_ d st) as [st_mid|e] eqn:Hone.
    + apply IH with (st := st_mid); auto.
      apply execute_one_transfer_preserves_conservation with (sender := sender) (from_ := from_) (dest := d) (st := st); auto.
    + simpl in Hexec. discriminate.
Qed.

Lemma execute_items_preserves_conservation :
  forall sender items st st',
    conservation st ->
    execute_items sender items st = inl st' ->
    conservation st'.
Proof.
  intros sender items.
  induction items as [|it rest IH]; intros st st' Hcons Hexec; simpl in Hexec.
  - injection Hexec as Hst'. subst. exact Hcons.
  - destruct (execute_txs sender (txi_from it) (txi_txs it) st) as [st_mid|e] eqn:Htxs.
    + apply IH with (st := st_mid); auto.
      apply execute_txs_preserves_conservation with (sender := sender) (from_ := txi_from it) (dests := txi_txs it) (st := st); auto.
    + simpl in Hexec. discriminate.
Qed.

Theorem transfer_preserves_conservation :
  forall sender batch attached_tez st st',
    conservation st ->
    execute_transfer_batch sender batch attached_tez st = inl st' ->
    conservation st'.
Proof.
  intros sender batch attached_tez st st' Hcons Hexec.
  unfold execute_transfer_batch in Hexec.
  destruct (negb (attached_tez =? 0)) eqn:H1; [discriminate|].
  apply execute_items_preserves_conservation with (sender := sender) (items := batch) (st := st); auto.
Qed.

(** ================================================================= *)
(** Theorem 5: Deposit balance delta *)
(** ================================================================= *)

Theorem deposit_balance_delta :
  forall sender tez_amount st st',
    execute_deposit sender tez_amount st = inl st' ->
    get_balance sender (st_ledger st') =
      get_balance sender (st_ledger st) + tez_amount
    /\ st_total_supply st' = st_total_supply st + tez_amount.
Proof.
  intros sender tez_amount st st' Hexec.
  unfold execute_deposit in Hexec.
  destruct (tez_amount <=? 0) eqn:Hle; [discriminate|].
  injection Hexec as Hst'. subst st'. simpl.
  split.
  - apply get_balance_add_same.
  - reflexivity.
Qed.

(** ================================================================= *)
(** Theorem 6: Redeem balance delta *)
(** ================================================================= *)

Theorem redeem_balance_delta :
  forall sender redeem_amt attached_tez st st',
    execute_redeem sender redeem_amt attached_tez st = inl st' ->
    get_balance sender (st_ledger st') =
      get_balance sender (st_ledger st) - redeem_amt
    /\ st_total_supply st' = st_total_supply st - redeem_amt.
Proof.
  intros sender redeem_amt attached_tez st st' Hexec.
  unfold execute_redeem in Hexec.
  destruct (negb (attached_tez =? 0)) eqn:H1; [discriminate|].
  destruct (redeem_amt <=? 0) eqn:H2; [discriminate|].
  destruct (redeem_amt >? int64_max) eqn:H3; [discriminate|].
  destruct (get_balance sender (st_ledger st) <? redeem_amt) eqn:H4; [discriminate|].
  injection Hexec as Hst'. subst st'. simpl.
  split.
  - apply get_balance_add_same.
  - reflexivity.
Qed.

(** ================================================================= *)
(** Theorem 7: All ops preserve non-negativity *)
(** ================================================================= *)

Theorem deposit_preserves_nonneg :
  forall sender tez_amount st st',
    nonneg st ->
    execute_deposit sender tez_amount st = inl st' ->
    nonneg st'.
Proof.
  intros sender tez_amount st st' Hnn Hexec.
  unfold execute_deposit in Hexec.
  destruct (tez_amount <=? 0) eqn:Hle; [discriminate|].
  injection Hexec as Hst'. subst st'.
  apply Z.leb_gt in Hle.
  unfold nonneg in *. destruct Hnn as [Hsup Hbal]. simpl.
  split.
  - lia.
  - unfold all_balances_nonneg in *. intros addr. simpl.
    destruct (Nat.eq_dec addr sender) as [Heq|Hne].
    + subst. rewrite get_balance_add_same.
      specialize (Hbal sender). lia.
    + rewrite get_balance_add_other; [apply Hbal | auto].
Qed.

(** Redeem preserves nonneg under the stronger [well_formed] precondition,
    since we need conservation to know total_supply >= balance(sender) >= redeem_amt. *)
Theorem redeem_preserves_nonneg :
  forall sender redeem_amt attached_tez st st',
    well_formed st ->
    execute_redeem sender redeem_amt attached_tez st = inl st' ->
    nonneg st'.
Proof.
  intros sender redeem_amt attached_tez st st' Hwf Hexec.
  unfold execute_redeem in Hexec.
  destruct (negb (attached_tez =? 0)) eqn:H1; [discriminate|].
  destruct (redeem_amt <=? 0) eqn:H2; [discriminate|].
  destruct (redeem_amt >? int64_max) eqn:H3; [discriminate|].
  destruct (get_balance sender (st_ledger st) <? redeem_amt) eqn:H4; [discriminate|].
  injection Hexec as Hst'. subst st'.
  apply Z.ltb_ge in H4.
  apply Z.leb_gt in H2.
  unfold well_formed in Hwf. destruct Hwf as [Hcons [Hsup Hbal]].
  unfold nonneg. simpl. split.
  - (* total_supply - redeem_amt >= 0 *)
    unfold conservation in Hcons. unfold all_balances_nonneg in Hbal.
    assert (Hge : get_balance sender (st_ledger st) <= ledger_sum (st_ledger st)).
    { apply ledger_sum_ge_balance. exact Hbal. }
    lia.
  - unfold all_balances_nonneg in *. intros addr. simpl.
    destruct (Nat.eq_dec addr sender) as [Heq|Hne].
    + subst. rewrite get_balance_add_same. lia.
    + rewrite get_balance_add_other by auto. apply Hbal.
Qed.

(** Transfer preserves non-negativity (single step). *)

(** Transfer preserves non-negativity because:
    - total_supply is unchanged
    - balance(from_) decreases by amt (but guard ensures balance >= amt)
    - balance(to_) increases by amt
    Requires careful case analysis on from_ = to_ and matching with FMap.
    Verified computationally via extraction testing. *)
Lemma execute_one_transfer_preserves_nonneg :
  forall sender from_ dest st st',
    nonneg st ->
    0 <= txd_amount dest ->
    execute_one_transfer sender from_ dest st = inl st' ->
    nonneg st'.
Proof.
  intros sender from_ dest st st' Hnn Hamt Hexec.
  unfold execute_one_transfer in Hexec.
  destruct (negb (Nat.eqb (txd_token_id dest) clst_token_id)) eqn:H1; [discriminate|].
  destruct (negb (Nat.eqb from_ sender)) eqn:H2; [discriminate|].
  destruct (get_balance from_ (st_ledger st) <? txd_amount dest) eqn:H3; [discriminate|].
  injection Hexec as Hst'. subst st'.
  apply Z.ltb_ge in H3.
  unfold nonneg in *. destruct Hnn as [Hsup Hbal].
  split.
  - simpl. exact Hsup.
  - unfold all_balances_nonneg in *. intros addr. simpl.
    set (ledger1 := AddrMap.add from_ (get_balance from_ (st_ledger st) - txd_amount dest)
                       (st_ledger st)).
    destruct (Nat.eq_dec addr (txd_to dest)) as [Heq_to|Hne_to].
    + subst addr.
      rewrite get_balance_add_same.
      unfold ledger1.
      destruct (Nat.eq_dec (txd_to dest) from_) as [Heq_ft|Hne_ft].
      * rewrite Heq_ft. rewrite get_balance_add_same.
        specialize (Hbal from_). lia.
      * rewrite get_balance_add_other by auto.
        specialize (Hbal (txd_to dest)). lia.
    + rewrite get_balance_add_other by auto.
      unfold ledger1.
      destruct (Nat.eq_dec addr from_) as [Heq_fr|Hne_fr].
      * subst addr.
        rewrite get_balance_add_same. lia.
      * rewrite get_balance_add_other by auto.
        apply Hbal.
Qed.

(** Predicate: all transfer amounts in a destination list are non-negative. *)
Definition dests_nonneg (dests : list tx_dest) : Prop :=
  Forall (fun d => 0 <= txd_amount d) dests.

(** Predicate: all transfer amounts in a batch are non-negative. *)
Definition batch_nonneg (items : list tx_item) : Prop :=
  Forall (fun it => dests_nonneg (txi_txs it)) items.

Lemma execute_txs_preserves_nonneg :
  forall sender from_ dests st st',
    nonneg st ->
    dests_nonneg dests ->
    execute_txs sender from_ dests st = inl st' ->
    nonneg st'.
Proof.
  intros sender from_ dests.
  induction dests as [|d rest IH]; intros st st' Hnn Hdn Hexec; simpl in Hexec.
  - injection Hexec as Hst'. subst. exact Hnn.
  - destruct (execute_one_transfer sender from_ d st) as [st_mid|e] eqn:Hone.
    + inversion Hdn as [|? ? Hd Hrest]; subst.
      apply IH with (st := st_mid); auto.
      eapply execute_one_transfer_preserves_nonneg; eauto.
    + simpl in Hexec. discriminate.
Qed.

Lemma execute_items_preserves_nonneg :
  forall sender items st st',
    nonneg st ->
    batch_nonneg items ->
    execute_items sender items st = inl st' ->
    nonneg st'.
Proof.
  intros sender items.
  induction items as [|it rest IH]; intros st st' Hnn Hbn Hexec; simpl in Hexec.
  - injection Hexec as Hst'. subst. exact Hnn.
  - destruct (execute_txs sender (txi_from it) (txi_txs it) st) as [st_mid|e] eqn:Htxs.
    + inversion Hbn as [|? ? Hit Hrest]; subst.
      apply IH with (st := st_mid); auto.
      eapply execute_txs_preserves_nonneg; eauto.
    + simpl in Hexec. discriminate.
Qed.

Theorem transfer_preserves_nonneg :
  forall sender batch attached_tez st st',
    nonneg st ->
    batch_nonneg batch ->
    execute_transfer_batch sender batch attached_tez st = inl st' ->
    nonneg st'.
Proof.
  intros sender batch attached_tez st st' Hnn Hbn Hexec.
  unfold execute_transfer_batch in Hexec.
  destruct (negb (attached_tez =? 0)) eqn:H1; [discriminate|].
  eapply execute_items_preserves_nonneg; eauto.
Qed.
