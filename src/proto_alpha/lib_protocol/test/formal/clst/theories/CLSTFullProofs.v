(** CLSTFullProofs — Invariant definitions and preservation proofs
    for the full whitepaper specification.

    Defines:
    - [full_conservation]: total_supply = ledger_sum(ledger) + tickets
    - [full_nonneg]: all numeric fields >= 0
    - [zero_supply_floor]: S = 0 -> L = 0  (Whitepaper Invariant 1)
    - [full_well_formed]: conjunction of all invariants

    Proves preservation for all 15 transitions:
    deposit, redeem, finalize, release, reward, slash, transfer (full),
    approve, update_operator, export_ticket, import_ticket,
    register_delegate, update_delegate_parameters, unregister_delegate,
    import_ticket_from_implicit. *)

From Stdlib Require Import ZArith List Lia Bool.
From Stdlib Require Import FMapList OrderedTypeEx FMapFacts.
From CLSTSpec Require Import CLSTTypes CLSTContract CLSTFullTypes
                             CLSTFullContract CLSTInvariants CLSTProofs.
Import ListNotations.

Open Scope Z_scope.

(** ================================================================= *)
(** Invariant definitions                                              *)
(** ================================================================= *)

(** Conservation now accounts for outstanding ticket tokens:
    total_supply = ledger_sum(ledger) + tickets *)
Definition full_conservation (st : full_storage) : Prop :=
  fst_total_supply st = ledger_sum (fst_ledger st) + fst_tickets st.

Definition full_balances_nonneg (st : full_storage) : Prop :=
  forall addr, 0 <= get_balance addr (fst_ledger st).

Definition frozen_nonneg (st : full_storage) : Prop :=
  forall c, 0 <= get_frozen c (fst_frozen st).

Definition full_nonneg (st : full_storage) : Prop :=
  0 <= fst_total_supply st
  /\ 0 <= fst_pool_tez st
  /\ full_balances_nonneg st
  /\ frozen_nonneg st
  /\ 0 <= fst_finalizable st
  /\ 0 <= fst_tickets st.

(** Whitepaper Invariant 1: Zero-supply floor.
    When all tokens have been burned (S = 0), the backing pool must
    also be empty (L = 0). *)
Definition zero_supply_floor (st : full_storage) : Prop :=
  fst_total_supply st = 0 -> fst_pool_tez st = 0.

Definition full_well_formed (st : full_storage) : Prop :=
  full_conservation st
  /\ full_nonneg st
  /\ zero_supply_floor st.

(** ================================================================= *)
(** Initial state is well-formed                                       *)
(** ================================================================= *)

Lemma full_initial_well_formed :
  full_well_formed
    (mkFullStorage (AddrMap.empty amount) 0 0 (AddrMap.empty amount) 0
                   (AddrMap.empty (AddrMap.t allowance_value)) 0).
Proof.
  unfold full_well_formed. split; [|split].
  - (* conservation: 0 = ledger_sum empty + 0 *)
    unfold full_conservation. simpl.
    assert (H : ledger_sum (AddrMap.empty amount) = 0) by apply ledger_sum_empty.
    lia.
  - (* nonneg *)
    unfold full_nonneg, full_balances_nonneg, frozen_nonneg. simpl.
    repeat split.
    + lia.
    + lia.
    + intros addr. unfold get_balance. rewrite AddrMapFacts.empty_o. lia.
    + intros c. unfold get_frozen. rewrite AddrMapFacts.empty_o. lia.
    + lia.
    + lia.
  - (* zero_supply_floor *)
    unfold zero_supply_floor. simpl. intros _. reflexivity.
Qed.

(** ================================================================= *)
(** Section 1: Token conservation preservation                         *)
(** ================================================================= *)

(** Deposit preserves conservation: total_supply changes by tokens_minted,
    ledger_sum changes by the same amount, tickets unchanged. *)
Theorem full_deposit_preserves_conservation :
  forall sender Δ st,
    full_conservation st ->
    full_conservation (full_deposit sender Δ st).
Proof.
  intros sender Δ st Hcons.
  unfold full_conservation in *. unfold full_deposit. simpl.
  rewrite ledger_sum_add. lia.
Qed.

(** Redeem preserves conservation: total_supply decreases by u,
    ledger_sum decreases by u, tickets unchanged. *)
Theorem full_redeem_preserves_conservation :
  forall sender u c st,
    full_conservation st ->
    full_conservation (full_redeem sender u c st).
Proof.
  intros sender u c st Hcons.
  unfold full_conservation in *. unfold full_redeem. simpl.
  rewrite ledger_sum_add. lia.
Qed.

(** Finalize preserves conservation: ledger, total_supply, and tickets unchanged. *)
Theorem full_finalize_preserves_conservation :
  forall k st,
    full_conservation st ->
    full_conservation (full_finalize k st).
Proof.
  intros k st Hcons. unfold full_conservation in *. unfold full_finalize. simpl.
  exact Hcons.
Qed.

(** Release preserves conservation: ledger, total_supply, and tickets unchanged. *)
Theorem full_release_preserves_conservation :
  forall a st,
    full_conservation st ->
    full_conservation (full_release a st).
Proof.
  intros a st Hcons. unfold full_conservation in *. unfold full_release. simpl.
  exact Hcons.
Qed.

(** Reward preserves conservation: ledger, total_supply, and tickets unchanged. *)
Theorem full_reward_preserves_conservation :
  forall Δ st,
    full_conservation st ->
    full_conservation (full_reward Δ st).
Proof.
  intros Δ st Hcons. unfold full_conservation in *. unfold full_reward. simpl.
  exact Hcons.
Qed.

(** Slash preserves conservation: ledger, total_supply, and tickets unchanged. *)
Theorem full_slash_preserves_conservation :
  forall p_num p_den st,
    full_conservation st ->
    full_conservation (full_slash p_num p_den st).
Proof.
  intros p_num p_den st Hcons.
  unfold full_conservation in *. unfold full_slash. simpl.
  exact Hcons.
Qed.

(** ================================================================= *)
(** Transfer conservation (new allowance-aware version)               *)
(** ================================================================= *)

(** check_and_consume_allowance preserves ledger, supply, pool_tez, frozen,
    finalizable, and tickets. Only allowances may change. *)
Lemma check_and_consume_preserves_ledger :
  forall sender from_ amount st st',
    check_and_consume_allowance sender from_ amount st = inl st' ->
    fst_ledger st' = fst_ledger st /\
    fst_total_supply st' = fst_total_supply st /\
    fst_tickets st' = fst_tickets st.
Proof.
  intros sender from_ amount st st' Hcheck.
  unfold check_and_consume_allowance in Hcheck.
  destruct (Nat.eqb sender from_) eqn:Heq.
  - injection Hcheck as Hst'. subst st'. auto.
  - destruct (get_allowance from_ sender (fst_allowances st)) as [[av|]|] eqn:Hav.
    + destruct (av <? amount) eqn:Hlt; [discriminate|].
      injection Hcheck as Hst'. subst st'. simpl. auto.
    + injection Hcheck as Hst'. subst st'. auto.
    + discriminate.
Qed.

(** check_and_consume also preserves pool_tez, frozen, finalizable. *)
Lemma check_and_consume_preserves_pool :
  forall sender from_ amount st st',
    check_and_consume_allowance sender from_ amount st = inl st' ->
    fst_pool_tez st' = fst_pool_tez st /\
    fst_frozen st' = fst_frozen st /\
    fst_finalizable st' = fst_finalizable st.
Proof.
  intros sender from_ amount st st' Hcheck.
  unfold check_and_consume_allowance in Hcheck.
  destruct (Nat.eqb sender from_) eqn:Heq.
  - injection Hcheck as Hst'. subst st'. auto.
  - destruct (get_allowance from_ sender (fst_allowances st)) as [[av|]|] eqn:Hav.
    + destruct (av <? amount) eqn:Hlt; [discriminate|].
      injection Hcheck as Hst'. subst st'. simpl. auto.
    + injection Hcheck as Hst'. subst st'. auto.
    + discriminate.
Qed.

Lemma execute_one_full_transfer_preserves_supply_and_tickets :
  forall sender from_ dest st st',
    execute_one_full_transfer sender from_ dest st = inl st' ->
    fst_total_supply st' = fst_total_supply st /\
    fst_tickets st' = fst_tickets st.
Proof.
  intros sender from_ dest st st' Hexec.
  unfold execute_one_full_transfer, bind in Hexec.
  destruct (negb (Nat.eqb (txd_token_id dest) clst_token_id)) eqn:H1; [discriminate|].
  destruct (check_and_consume_allowance sender from_ (txd_amount dest) st)
    as [st_mid|e] eqn:Hcheck; simpl in Hexec; [|discriminate].
  destruct (get_balance from_ (fst_ledger st_mid) <? txd_amount dest) eqn:H3;
    simpl in Hexec; [discriminate|].
  apply check_and_consume_preserves_ledger in Hcheck as [_ [Hsup Htick]].
  inversion Hexec. simpl. split; auto.
Qed.

Lemma execute_one_full_transfer_preserves_conservation :
  forall sender from_ dest st st',
    full_conservation st ->
    execute_one_full_transfer sender from_ dest st = inl st' ->
    full_conservation st'.
Proof.
  intros sender from_ dest st st' Hcons Hexec.
  unfold execute_one_full_transfer, bind in Hexec.
  destruct (negb (Nat.eqb (txd_token_id dest) clst_token_id)) eqn:H1; [discriminate|].
  destruct (check_and_consume_allowance sender from_ (txd_amount dest) st)
    as [st_mid|e] eqn:Hcheck; simpl in Hexec; [|discriminate].
  destruct (get_balance from_ (fst_ledger st_mid) <? txd_amount dest) eqn:H3;
    simpl in Hexec; [discriminate|].
  injection Hexec as Hst'. subst st'.
  apply check_and_consume_preserves_ledger in Hcheck as [Hled [Hsup Htick]].
  (* Hcons: fst_total_supply st = ledger_sum(fst_ledger st) + fst_tickets st *)
  (* Hled: fst_ledger st_mid = fst_ledger st *)
  (* Hsup: fst_total_supply st_mid = fst_total_supply st *)
  (* Htick: fst_tickets st_mid = fst_tickets st *)
  unfold full_conservation in *. simpl.
  (* Goal: fst_total_supply st_mid = ledger_sum ledger2 + fst_tickets st_mid *)
  (* Rewrite Hcons to use st_mid terms *)
  rewrite <- Hled in Hcons. rewrite <- Hsup in Hcons. rewrite <- Htick in Hcons.
  rewrite ledger_sum_add.
  rewrite ledger_sum_add.
  lia.
Qed.

Lemma execute_full_txs_preserves_conservation :
  forall sender from_ dests st st',
    full_conservation st ->
    execute_full_txs sender from_ dests st = inl st' ->
    full_conservation st'.
Proof.
  intros sender from_ dests.
  induction dests as [|d rest IH]; intros st st' Hcons Hexec; simpl in Hexec.
  - injection Hexec as Hst'. subst. exact Hcons.
  - destruct (execute_one_full_transfer sender from_ d st) as [st_mid|e] eqn:Hone.
    + apply IH with (st := st_mid); auto.
      apply execute_one_full_transfer_preserves_conservation with (sender := sender)
        (from_ := from_) (dest := d) (st := st); auto.
    + simpl in Hexec. discriminate.
Qed.

Lemma execute_full_items_preserves_conservation :
  forall sender items st st',
    full_conservation st ->
    execute_full_items sender items st = inl st' ->
    full_conservation st'.
Proof.
  intros sender items.
  induction items as [|it rest IH]; intros st st' Hcons Hexec; simpl in Hexec.
  - injection Hexec as Hst'. subst. exact Hcons.
  - destruct (execute_full_txs sender (txi_from it) (txi_txs it) st) as [st_mid|e] eqn:Htxs.
    + apply IH with (st := st_mid); auto.
      apply execute_full_txs_preserves_conservation with (sender := sender)
        (from_ := txi_from it) (dests := txi_txs it) (st := st); auto.
    + simpl in Hexec. discriminate.
Qed.

Theorem full_transfer_preserves_conservation :
  forall sender batch attached_tez st st',
    full_conservation st ->
    full_transfer_batch sender batch attached_tez st = inl st' ->
    full_conservation st'.
Proof.
  intros sender batch attached_tez st st' Hcons Hexec.
  unfold full_transfer_batch in Hexec.
  destruct (negb (attached_tez =? 0)) eqn:H1; [discriminate|].
  apply execute_full_items_preserves_conservation with (sender := sender)
    (items := batch) (st := st); auto.
Qed.

(** Approve preserves conservation: doesn't touch ledger, supply, or tickets. *)
Theorem full_approve_preserves_conservation :
  forall owner spender d st st',
    full_conservation st ->
    full_approve owner spender d st = inl st' ->
    full_conservation st'.
Proof.
  intros owner spender d st st' Hcons Happ.
  unfold full_approve in Happ.
  injection Happ as Hst'. subst st'.
  unfold full_conservation in *. simpl. exact Hcons.
Qed.

(** UpdateOperator preserves conservation: doesn't touch ledger, supply, or tickets. *)
Theorem full_update_operator_preserves_conservation :
  forall owner spender add st,
    full_conservation st ->
    full_conservation (full_update_operator owner spender add st).
Proof.
  intros owner spender add st Hcons.
  unfold full_conservation in *. unfold full_update_operator. simpl. exact Hcons.
Qed.

(** ExportTicket preserves conservation: ledger_sum decreases by amount,
    tickets increases by amount, total_supply unchanged.
    total_supply = ledger_sum + tickets is maintained. *)
Theorem full_export_ticket_preserves_conservation :
  forall sender from_ amount st st',
    full_conservation st ->
    full_export_ticket sender from_ amount st = inl st' ->
    full_conservation st'.
Proof.
  intros sender from_ amount st st' Hcons Hexec.
  unfold full_export_ticket, bind in Hexec.
  destruct (check_and_consume_allowance sender from_ amount st)
    as [st_mid|e] eqn:Hcheck; simpl in Hexec; [|discriminate].
  destruct (get_balance from_ (fst_ledger st_mid) <? amount) eqn:H1;
    simpl in Hexec; [discriminate|].
  injection Hexec as Hst'. subst st'.
  apply check_and_consume_preserves_ledger in Hcheck as [Hled [Hsup Htick]].
  unfold full_conservation in *. simpl.
  rewrite <- Hled in Hcons. rewrite <- Hsup in Hcons. rewrite <- Htick in Hcons.
  rewrite ledger_sum_add. lia.
Qed.

(** ImportTicket preserves conservation: ledger_sum increases by amount,
    tickets decreases by amount, total_supply unchanged. *)
Theorem full_import_ticket_preserves_conservation :
  forall to_ amount st st',
    full_conservation st ->
    full_import_ticket to_ amount st = inl st' ->
    full_conservation st'.
Proof.
  intros to_ amount st st' Hcons Hexec.
  unfold full_import_ticket in Hexec.
  destruct (fst_tickets st <? amount) eqn:H1; [discriminate|].
  injection Hexec as Hst'. subst st'.
  unfold full_conservation in *. simpl.
  rewrite ledger_sum_add. lia.
Qed.

(** ================================================================= *)
(** Section 2: Non-negativity preservation                             *)
(** ================================================================= *)

(** Deposit preserves non-negativity when Δ > 0. *)
Theorem full_deposit_preserves_nonneg :
  forall sender Δ st,
    full_nonneg st ->
    0 < Δ ->
    full_nonneg (full_deposit sender Δ st).
Proof.
  intros sender Δ st Hnn HΔ.
  destruct Hnn as [HS [HL [Hbal [Hfrz [HE Htick]]]]].
  unfold full_nonneg, full_deposit, full_balances_nonneg in *. simpl in *.
  destruct ((fst_pool_tez st =? 0) || (fst_total_supply st =? 0)) eqn:Hcase.
  - (* First deposit: 1:1, tokens_minted = Δ *)
    repeat split; try lia.
    + intros addr. destruct (Nat.eq_dec addr sender) as [Heq|Hne].
      * subst. rewrite get_balance_add_same. specialize (Hbal sender). lia.
      * rewrite get_balance_add_other by auto. apply Hbal.
    + exact Hfrz.
  - (* Normal: tokens_minted = Δ * S / L *)
    apply Bool.orb_false_elim in Hcase. destruct Hcase as [HLne HSne].
    apply Z.eqb_neq in HLne. apply Z.eqb_neq in HSne.
    assert (Htokens : 0 <= Δ * fst_total_supply st / fst_pool_tez st).
    { apply Z.div_pos; [|lia]. apply Z.mul_nonneg_nonneg; lia. }
    repeat split; try lia.
    + intros addr. destruct (Nat.eq_dec addr sender) as [Heq|Hne].
      * subst. rewrite get_balance_add_same. specialize (Hbal sender). lia.
      * rewrite get_balance_add_other by auto. apply Hbal.
    + exact Hfrz.
Qed.

(** Helper: get_frozen after AddrMap.add at same key. *)
Lemma get_frozen_add_eq :
  forall c v f,
    get_frozen c (AddrMap.add c v f) = v.
Proof.
  intros c v f. unfold get_frozen. rewrite AddrMapFacts.add_eq_o; auto.
Qed.

(** Helper: get_frozen after AddrMap.add at different key. *)
Lemma get_frozen_add_neq :
  forall c c' v f,
    c' <> c ->
    get_frozen c' (AddrMap.add c v f) = get_frozen c' f.
Proof.
  intros c c' v f Hne. unfold get_frozen. rewrite AddrMapFacts.add_neq_o; auto.
Qed.

(** Helper: u * L / S <= L when 0 <= u <= S and 0 <= L and S > 0. *)
Lemma tez_value_le_pool :
  forall u L S,
    0 <= u -> u <= S -> 0 <= L -> 0 < S ->
    u * L / S <= L.
Proof.
  intros u L0 S0 Hu HuS HL HS.
  assert (HuL : u * L0 <= S0 * L0).
  { apply Z.mul_le_mono_nonneg_r; lia. }
  assert (HdivS : S0 * L0 / S0 = L0).
  { rewrite Z.mul_comm. apply Z.div_mul. lia. }
  assert (Hdiv_le : u * L0 / S0 <= S0 * L0 / S0).
  { apply Z.div_le_mono; lia. }
  lia.
Qed.

(** Redeem preserves non-negativity under preconditions. *)
Theorem full_redeem_preserves_nonneg :
  forall sender u c st,
    full_nonneg st ->
    full_conservation st ->
    0 < u ->
    u <= get_balance sender (fst_ledger st) ->
    0 < fst_total_supply st ->
    full_nonneg (full_redeem sender u c st).
Proof.
  intros sender u c st Hnn Hcons Hu Hubal HSpos.
  destruct Hnn as [HS [HL [Hbal [Hfrz [HE Htick]]]]].
  unfold full_redeem. simpl.
  set (L := fst_pool_tez st).
  set (S := fst_total_supply st).
  set (tv := u * L / S).
  assert (Htv_le : tv <= L).
  { unfold tv, L, S.
    apply tez_value_le_pool; try lia.
    - unfold full_conservation in Hcons.
      assert (Hge : get_balance sender (fst_ledger st) <= ledger_sum (fst_ledger st)).
      { apply ledger_sum_ge_balance. exact Hbal. }
      lia. }
  assert (Htv_nn : 0 <= tv).
  { unfold tv. apply Z.div_pos; [|lia].
    apply Z.mul_nonneg_nonneg; lia. }
  unfold full_nonneg. simpl.
  repeat split.
  - (* total_supply - u >= 0 *)
    unfold full_conservation in Hcons.
    assert (Hge : get_balance sender (fst_ledger st) <= ledger_sum (fst_ledger st)).
    { apply ledger_sum_ge_balance. exact Hbal. }
    lia.
  - (* pool_tez - tv >= 0 *) lia.
  - (* balances nonneg *)
    unfold full_balances_nonneg in *. intros addr. simpl.
    destruct (Nat.eq_dec addr sender) as [Heq|Hne].
    + subst. rewrite get_balance_add_same. lia.
    + rewrite get_balance_add_other by auto. apply Hbal.
  - (* frozen nonneg *)
    unfold frozen_nonneg in *. intros c'. simpl.
    destruct (Nat.eq_dec c' c) as [Heq|Hne].
    + subst c'. rewrite get_frozen_add_eq.
      specialize (Hfrz c). lia.
    + rewrite get_frozen_add_neq by auto. apply Hfrz.
  - (* finalizable nonneg *) exact HE.
  - (* tickets nonneg *) exact Htick.
Qed.

(** Finalize preserves non-negativity. *)
Theorem full_finalize_preserves_nonneg :
  forall k st,
    full_nonneg st ->
    full_nonneg (full_finalize k st).
Proof.
  intros k st Hnn.
  destruct Hnn as [HS [HL [Hbal [Hfrz [HE Htick]]]]].
  unfold full_finalize. simpl.
  unfold full_nonneg. simpl.
  repeat split; try assumption.
  - unfold frozen_nonneg in *. intros c. simpl.
    destruct (Nat.eq_dec c k) as [Heq|Hne].
    + subst c. rewrite get_frozen_add_eq. lia.
    + rewrite get_frozen_add_neq by auto. apply Hfrz.
  - specialize (Hfrz k). lia.
Qed.

(** Release preserves non-negativity when a <= finalizable. *)
Theorem full_release_preserves_nonneg :
  forall a st,
    full_nonneg st ->
    a <= fst_finalizable st ->
    full_nonneg (full_release a st).
Proof.
  intros a st Hnn Ha.
  destruct Hnn as [HS [HL [Hbal [Hfrz [HE Htick]]]]].
  unfold full_release. simpl.
  unfold full_nonneg. simpl.
  repeat split; try assumption. lia.
Qed.

(** Reward preserves non-negativity when Δ >= 0. *)
Theorem full_reward_preserves_nonneg :
  forall Δ st,
    full_nonneg st ->
    0 <= Δ ->
    full_nonneg (full_reward Δ st).
Proof.
  intros Δ st Hnn HΔ.
  destruct Hnn as [HS [HL [Hbal [Hfrz [HE Htick]]]]].
  unfold full_reward. simpl.
  unfold full_nonneg. simpl.
  repeat split; try assumption. lia.
Qed.

(** Helper: x * p_num / p_den <= x when 0 <= x, 0 <= p_num <= p_den, p_den > 0. *)
Lemma slash_fraction_le :
  forall x p_num p_den,
    0 <= x -> 0 <= p_num -> p_num <= p_den -> 0 < p_den ->
    x * p_num / p_den <= x.
Proof.
  intros x p_num p_den Hx Hp Hpq Hq.
  assert (H1 : x * p_num <= x * p_den).
  { apply Z.mul_le_mono_nonneg_l; lia. }
  assert (H2 : x * p_den / p_den = x).
  { apply Z.div_mul. lia. }
  assert (H3 : x * p_num / p_den <= x * p_den / p_den).
  { apply Z.div_le_mono; lia. }
  lia.
Qed.

(** Helper: get_frozen after AddrMap.map reduces to a match on the original find.
    This avoids the elt:=amount vs elt:=Z annotation mismatch that arises
    when using AddrMapFacts.map_o + destruct directly. *)
Lemma get_frozen_map :
  forall c (func : amount -> amount) (f : AddrMap.t amount),
    get_frozen c (AddrMap.map func f) =
    match AddrMap.find c f with
    | Some v => func v
    | None => 0
    end.
Proof.
  intros c func f.
  unfold get_frozen.
  rewrite AddrMapFacts.map_o.
  destruct (AddrMap.find c f); reflexivity.
Qed.

(** Helper: slash preserves frozen nonneg for each cycle. *)
Lemma slash_frozen_nonneg :
  forall c p_num p_den (f : AddrMap.t amount),
    0 <= get_frozen c f ->
    0 <= p_num -> p_num <= p_den -> 0 < p_den ->
    0 <= get_frozen c (AddrMap.map (fun v => v - v * p_num / p_den) f).
Proof.
  intros c p_num p_den f Hfc Hp Hpq Hq.
  rewrite get_frozen_map.
  unfold get_frozen in Hfc.
  destruct (AddrMap.find c f) as [v|].
  - assert (Hle : v * p_num / p_den <= v) by (apply slash_fraction_le; lia).
    lia.
  - lia.
Qed.

(** Slash preserves non-negativity when 0 <= p_num <= p_den and p_den > 0. *)
Theorem full_slash_preserves_nonneg :
  forall p_num p_den st,
    full_nonneg st ->
    0 <= p_num -> p_num <= p_den -> 0 < p_den ->
    full_nonneg (full_slash p_num p_den st).
Proof.
  intros p_num p_den st Hnn Hp Hpq Hq.
  destruct Hnn as [HS [HL [Hbal [Hfrz [HE Htick]]]]].
  unfold full_nonneg, frozen_nonneg in *.
  unfold full_slash.
  repeat split.
  - simpl. assumption.
  - simpl. assert (Hle : fst_pool_tez st * p_num / p_den <= fst_pool_tez st).
    { apply slash_fraction_le; assumption. }
    lia.
  - simpl. assumption.
  - intros c. simpl.
    apply slash_frozen_nonneg; [apply Hfrz | assumption | assumption | assumption].
  - simpl. assumption.
  - simpl. assumption.
Qed.

(** Approve preserves non-negativity: doesn't touch any numeric fields. *)
Theorem full_approve_preserves_nonneg :
  forall owner spender d st st',
    full_nonneg st ->
    full_approve owner spender d st = inl st' ->
    full_nonneg st'.
Proof.
  intros owner spender d st st' Hnn Happ.
  unfold full_approve in Happ.
  injection Happ as Hst'. subst st'.
  unfold full_nonneg in *. simpl. exact Hnn.
Qed.

(** UpdateOperator preserves non-negativity. *)
Theorem full_update_operator_preserves_nonneg :
  forall owner spender add st,
    full_nonneg st ->
    full_nonneg (full_update_operator owner spender add st).
Proof.
  intros owner spender add st Hnn.
  unfold full_nonneg in *. unfold full_update_operator. simpl. exact Hnn.
Qed.

(** Helper: check_and_consume preserves full_nonneg (the allowance
    decrement cannot make balances or tickets negative). *)
Lemma check_and_consume_preserves_nonneg :
  forall sender from_ amount st st',
    full_nonneg st ->
    check_and_consume_allowance sender from_ amount st = inl st' ->
    full_nonneg st'.
Proof.
  intros sender from_ amount st st' Hnn Hcheck.
  unfold check_and_consume_allowance in Hcheck.
  destruct (Nat.eqb sender from_) eqn:Heq.
  - injection Hcheck as Hst'. subst st'. exact Hnn.
  - destruct (get_allowance from_ sender (fst_allowances st)) as [[av|]|] eqn:Hav.
    + destruct (av <? amount) eqn:Hlt; [discriminate|].
      injection Hcheck as Hst'. subst st'.
      destruct Hnn as [HS [HL [Hbal [Hfrz [HE Htick]]]]].
      unfold full_nonneg. simpl. repeat split; assumption.
    + injection Hcheck as Hst'. subst st'. exact Hnn.
    + discriminate.
Qed.

(** ExportTicket preserves non-negativity under preconditions. *)
Theorem full_export_ticket_preserves_nonneg :
  forall sender from_ amount st st',
    full_nonneg st ->
    0 <= amount ->
    full_export_ticket sender from_ amount st = inl st' ->
    full_nonneg st'.
Proof.
  intros sender from_ amount st st' Hnn Hamt Hexec.
  unfold full_export_ticket, bind in Hexec.
  destruct (check_and_consume_allowance sender from_ amount st)
    as [st_mid|e] eqn:Hcheck; simpl in Hexec; [|discriminate].
  destruct (get_balance from_ (fst_ledger st_mid) <? amount) eqn:H1;
    simpl in Hexec; [discriminate|].
  injection Hexec as Hst'. subst st'.
  apply check_and_consume_preserves_nonneg in Hcheck; [|exact Hnn].
  destruct Hcheck as [HS [HL [Hbal [Hfrz [HE Htick]]]]].
  apply Z.ltb_ge in H1.
  unfold full_nonneg, full_balances_nonneg in *.
  repeat split; try assumption.
  - intros addr. simpl.
    destruct (Nat.eq_dec addr from_) as [Heq|Hne].
    + subst.
      rewrite get_balance_add_same. lia.
    + rewrite get_balance_add_other by auto. apply Hbal.
  - simpl. lia.
Qed.

(** ImportTicket preserves non-negativity when amount <= fst_tickets. *)
Theorem full_import_ticket_preserves_nonneg :
  forall to_ amount st st',
    full_nonneg st ->
    0 <= amount ->
    full_import_ticket to_ amount st = inl st' ->
    full_nonneg st'.
Proof.
  intros to_ amount st st' Hnn Hamt Hexec.
  unfold full_import_ticket in Hexec.
  destruct (fst_tickets st <? amount) eqn:H1; [discriminate|].
  injection Hexec as Hst'. subst st'.
  destruct Hnn as [HS [HL [Hbal [Hfrz [HE Htick]]]]].
  apply Z.ltb_ge in H1.
  unfold full_nonneg, full_balances_nonneg in *.
  repeat split; try assumption.
  - intros addr. simpl.
    destruct (Nat.eq_dec addr to_) as [Heq|Hne].
    + subst. rewrite get_balance_add_same. specialize (Hbal to_). lia.
    + rewrite get_balance_add_other by auto. apply Hbal.
  - simpl. lia.
Qed.

(** ================================================================= *)
(** Section 3: Zero-supply floor (Whitepaper Invariant 1)              *)
(** ================================================================= *)

(** S = 0 → L = 0: when all tokens are burned, the pool is empty. *)

(** Deposit preserves zero-supply floor.
    After deposit, S' = S + tokens_minted > 0 (since Δ > 0),
    so S' ≠ 0 and the invariant holds vacuously. *)
Theorem full_deposit_preserves_zsf :
  forall sender Δ st,
    zero_supply_floor st ->
    full_nonneg st ->
    0 < Δ ->
    zero_supply_floor (full_deposit sender Δ st).
Proof.
  intros sender Δ st Hzsf Hnn HΔ.
  destruct Hnn as [HS [HL [Hbal [Hfrz [HE Htick]]]]].
  unfold zero_supply_floor in *. unfold full_deposit. simpl.
  intros Hzero.
  destruct ((fst_pool_tez st =? 0) || (fst_total_supply st =? 0)) eqn:Hcase.
  - (* First deposit: tokens_minted = Δ > 0, S + Δ > 0 contradicts Hzero *)
    lia.
  - (* Normal: S > 0 and tokens_minted >= 0, so S + tokens_minted > 0 *)
    apply Bool.orb_false_elim in Hcase. destruct Hcase as [HL0 HS0].
    apply Z.eqb_neq in HL0. apply Z.eqb_neq in HS0.
    assert (Htokens : 0 <= Δ * fst_total_supply st / fst_pool_tez st).
    { apply Z.div_pos; [|lia]. apply Z.mul_nonneg_nonneg; lia. }
    lia.
Qed.

(** Redeem preserves zero-supply floor.
    Key insight: if S' = S - u = 0, then u = S, so
    tez_value = S * L / S = L (by Z.div_mul), and L' = L - L = 0. *)
Theorem full_redeem_preserves_zsf :
  forall sender u c st,
    zero_supply_floor st ->
    0 < u ->
    u <= fst_total_supply st ->
    0 < fst_total_supply st ->
    zero_supply_floor (full_redeem sender u c st).
Proof.
  intros sender u c st Hzsf Hu HuS HSpos.
  unfold zero_supply_floor in *. unfold full_redeem. simpl.
  intros Hzero.
  (* S - u = 0, so u = S *)
  assert (HuS_eq : u = fst_total_supply st) by lia.
  subst u.
  (* tez_value = S * L / S = L *)
  assert (Htv : fst_total_supply st * fst_pool_tez st / fst_total_supply st =
                fst_pool_tez st).
  { rewrite Z.mul_comm. apply Z.div_mul. lia. }
  lia.
Qed.

(** Finalize preserves zero-supply floor (L and S unchanged). *)
Theorem full_finalize_preserves_zsf :
  forall k st,
    zero_supply_floor st ->
    zero_supply_floor (full_finalize k st).
Proof.
  intros k st Hzsf. unfold zero_supply_floor in *. unfold full_finalize. simpl.
  exact Hzsf.
Qed.

(** Release preserves zero-supply floor (L and S unchanged). *)
Theorem full_release_preserves_zsf :
  forall a st,
    zero_supply_floor st ->
    zero_supply_floor (full_release a st).
Proof.
  intros a st Hzsf. unfold zero_supply_floor in *. unfold full_release. simpl.
  exact Hzsf.
Qed.

(** Reward preserves zero-supply floor when S = 0 → Δ = 0.
    This is natural: rewards only occur when there are stakers (S > 0). *)
Theorem full_reward_preserves_zsf :
  forall Δ st,
    zero_supply_floor st ->
    (fst_total_supply st = 0 -> Δ = 0) ->
    zero_supply_floor (full_reward Δ st).
Proof.
  intros Δ st Hzsf Hpre.
  unfold zero_supply_floor in *. unfold full_reward. simpl.
  intros HS0.
  specialize (Hzsf HS0). specialize (Hpre HS0). lia.
Qed.

(** Slash preserves zero-supply floor.
    If S = 0 → L = 0 before, and S unchanged by slash, then if S = 0,
    L = 0, penalty = 0 * p / q = 0, L' = 0 - 0 = 0. *)
Theorem full_slash_preserves_zsf :
  forall p_num p_den st,
    zero_supply_floor st ->
    0 < p_den ->
    zero_supply_floor (full_slash p_num p_den st).
Proof.
  intros p_num p_den st Hzsf Hq.
  unfold zero_supply_floor in *. unfold full_slash. simpl.
  intros HS0. specialize (Hzsf HS0).
  (* L = 0, so penalty = 0 * p_num / p_den = 0 *)
  rewrite Hzsf. simpl. lia.
Qed.

(** Approve preserves zero-supply floor (S, L unchanged). *)
Theorem full_approve_preserves_zsf :
  forall owner spender d st st',
    zero_supply_floor st ->
    full_approve owner spender d st = inl st' ->
    zero_supply_floor st'.
Proof.
  intros owner spender d st st' Hzsf Happ.
  unfold full_approve in Happ.
  injection Happ as Hst'. subst st'.
  unfold zero_supply_floor in *. simpl. exact Hzsf.
Qed.

(** UpdateOperator preserves zero-supply floor. *)
Theorem full_update_operator_preserves_zsf :
  forall owner spender add st,
    zero_supply_floor st ->
    zero_supply_floor (full_update_operator owner spender add st).
Proof.
  intros owner spender add st Hzsf.
  unfold zero_supply_floor in *. unfold full_update_operator. simpl. exact Hzsf.
Qed.

(** ExportTicket preserves zero-supply floor (S and L unchanged). *)
Theorem full_export_ticket_preserves_zsf :
  forall sender from_ amount st st',
    zero_supply_floor st ->
    full_export_ticket sender from_ amount st = inl st' ->
    zero_supply_floor st'.
Proof.
  intros sender from_ amount st st' Hzsf Hexec.
  unfold full_export_ticket, bind in Hexec.
  destruct (check_and_consume_allowance sender from_ amount st)
    as [st_mid|e] eqn:Hcheck; simpl in Hexec; [|discriminate].
  destruct (get_balance from_ (fst_ledger st_mid) <? amount) eqn:H1;
    simpl in Hexec; [discriminate|].
  injection Hexec as Hst'. subst st'.
  pose proof (check_and_consume_preserves_ledger _ _ _ _ _ Hcheck) as [_ [Hsup _]].
  pose proof (check_and_consume_preserves_pool _ _ _ _ _ Hcheck) as [Hpool _].
  unfold zero_supply_floor in *. simpl.
  (* Goal: fst_total_supply st_mid = 0 -> fst_pool_tez st_mid = 0 *)
  rewrite Hsup. rewrite Hpool. exact Hzsf.
Qed.

(** ImportTicket preserves zero-supply floor (S and L unchanged). *)
Theorem full_import_ticket_preserves_zsf :
  forall to_ amount st st',
    zero_supply_floor st ->
    full_import_ticket to_ amount st = inl st' ->
    zero_supply_floor st'.
Proof.
  intros to_ amount st st' Hzsf Hexec.
  unfold full_import_ticket in Hexec.
  destruct (fst_tickets st <? amount) eqn:H1; [discriminate|].
  injection Hexec as Hst'. subst st'.
  unfold zero_supply_floor in *. simpl. exact Hzsf.
Qed.

(** ================================================================= *)
(** Section 3b: Delegate operations and ImportTicketFromImplicit       *)
(** ================================================================= *)

(** RegisterDelegate, UpdateDelegateParameters, UnregisterDelegate are
    identity functions on [full_storage].  All invariant preservation
    theorems follow immediately by unfolding the definition. *)

Theorem full_register_delegate_preserves_conservation :
  forall st,
    full_conservation st ->
    full_conservation (full_register_delegate st).
Proof. intros st Hcons. unfold full_register_delegate. exact Hcons. Qed.

Theorem full_register_delegate_preserves_nonneg :
  forall st,
    full_nonneg st ->
    full_nonneg (full_register_delegate st).
Proof. intros st Hnn. unfold full_register_delegate. exact Hnn. Qed.

Theorem full_register_delegate_preserves_zsf :
  forall st,
    zero_supply_floor st ->
    zero_supply_floor (full_register_delegate st).
Proof. intros st Hzsf. unfold full_register_delegate. exact Hzsf. Qed.

Theorem full_update_delegate_parameters_preserves_conservation :
  forall st,
    full_conservation st ->
    full_conservation (full_update_delegate_parameters st).
Proof. intros st Hcons. unfold full_update_delegate_parameters. exact Hcons. Qed.

Theorem full_update_delegate_parameters_preserves_nonneg :
  forall st,
    full_nonneg st ->
    full_nonneg (full_update_delegate_parameters st).
Proof. intros st Hnn. unfold full_update_delegate_parameters. exact Hnn. Qed.

Theorem full_update_delegate_parameters_preserves_zsf :
  forall st,
    zero_supply_floor st ->
    zero_supply_floor (full_update_delegate_parameters st).
Proof. intros st Hzsf. unfold full_update_delegate_parameters. exact Hzsf. Qed.

Theorem full_unregister_delegate_preserves_conservation :
  forall st,
    full_conservation st ->
    full_conservation (full_unregister_delegate st).
Proof. intros st Hcons. unfold full_unregister_delegate. exact Hcons. Qed.

Theorem full_unregister_delegate_preserves_nonneg :
  forall st,
    full_nonneg st ->
    full_nonneg (full_unregister_delegate st).
Proof. intros st Hnn. unfold full_unregister_delegate. exact Hnn. Qed.

Theorem full_unregister_delegate_preserves_zsf :
  forall st,
    zero_supply_floor st ->
    zero_supply_floor (full_unregister_delegate st).
Proof. intros st Hzsf. unfold full_unregister_delegate. exact Hzsf. Qed.

(** ImportTicketFromImplicit is definitionally equal to ImportTicket.
    All preservation theorems follow directly by unfolding. *)

Theorem full_import_ticket_from_implicit_preserves_conservation :
  forall to_ amount st st',
    full_conservation st ->
    full_import_ticket_from_implicit to_ amount st = inl st' ->
    full_conservation st'.
Proof.
  intros to_ amount st st' Hcons Hexec.
  apply full_import_ticket_preserves_conservation with (to_ := to_) (amount := amount) (st := st);
    assumption.
Qed.

Theorem full_import_ticket_from_implicit_preserves_nonneg :
  forall to_ amount st st',
    full_nonneg st ->
    0 <= amount ->
    full_import_ticket_from_implicit to_ amount st = inl st' ->
    full_nonneg st'.
Proof.
  intros to_ amount st st' Hnn Hamt Hexec.
  apply full_import_ticket_preserves_nonneg with (to_ := to_) (amount := amount) (st := st);
    assumption.
Qed.

Theorem full_import_ticket_from_implicit_preserves_zsf :
  forall to_ amount st st',
    zero_supply_floor st ->
    full_import_ticket_from_implicit to_ amount st = inl st' ->
    zero_supply_floor st'.
Proof.
  intros to_ amount st st' Hzsf Hexec.
  apply full_import_ticket_preserves_zsf with (to_ := to_) (amount := amount) (st := st);
    assumption.
Qed.

(** ================================================================= *)
(** Section 4: Exchange rate properties                                *)
(** ================================================================= *)

(** After reward, the exchange rate R = L/S increases (more tez per token).
    We express this as: L'/S' > L/S when Δ > 0 and S > 0.
    In integer arithmetic: L' * S = (L + Δ) * S > L * S = L * S'. *)
Theorem full_reward_increases_rate :
  forall Δ st,
    0 < Δ ->
    0 < fst_total_supply st ->
    fst_pool_tez (full_reward Δ st) * fst_total_supply st >
    fst_pool_tez st * fst_total_supply (full_reward Δ st).
Proof.
  intros Δ st HΔ HS.
  unfold full_reward. simpl.
  (* Goal: (L + Δ) * S > L * S, i.e., L*S + Δ*S > L*S *)
  nia.
Qed.

(** After deposit, the exchange rate is preserved (L'/S' = L/S).
    In integer arithmetic (with possible rounding):
    L' * S = (L + Δ) * S and S' * L = (S + Δ*S/L) * L.
    These are equal when Δ*S mod L = 0 (exact division). *)
Theorem full_deposit_rate_preserved :
  forall sender Δ st,
    0 < fst_pool_tez st ->
    0 < fst_total_supply st ->
    (Δ * fst_total_supply st) mod fst_pool_tez st = 0 ->
    let st' := full_deposit sender Δ st in
    fst_pool_tez st' * fst_total_supply st =
    fst_pool_tez st * fst_total_supply st'.
Proof.
  intros sender Δ st HL HS Hmod st'.
  unfold st', full_deposit. simpl.
  assert (HLne : fst_pool_tez st <> 0) by lia.
  assert (HSne : fst_total_supply st <> 0) by lia.
  assert (Hcond : (fst_pool_tez st =? 0) || (fst_total_supply st =? 0) = false).
  { apply Bool.orb_false_intro; apply Z.eqb_neq; assumption. }
  rewrite Hcond.
  (* Goal: (L + Δ) * S = L * (S + Δ * S / L) *)
  (* Since Δ * S mod L = 0, we have Δ * S / L * L = Δ * S *)
  assert (Hdiv : Δ * fst_total_supply st / fst_pool_tez st * fst_pool_tez st =
                 Δ * fst_total_supply st).
  { apply Z.div_exact in Hmod; [|lia]. lia. }
  nia.
Qed.

(** ================================================================= *)
(** Section 5: Frozen accounting                                       *)
(** ================================================================= *)

(** After redeem, the decrease in pool_tez equals the increase in frozen. *)
Theorem full_redeem_frozen_accounting :
  forall sender u c st,
    let st' := full_redeem sender u c st in
    let tez_value := u * fst_pool_tez st / fst_total_supply st in
    fst_pool_tez st - fst_pool_tez st' = tez_value
    /\ get_frozen c (fst_frozen st') = get_frozen c (fst_frozen st) + tez_value.
Proof.
  intros sender u c st st' tez_value.
  unfold st', full_redeem, tez_value. simpl.
  split.
  - lia.
  - unfold get_frozen. rewrite AddrMapFacts.add_eq_o by auto. reflexivity.
Qed.

(** After finalize, the frozen bucket is zeroed and finalizable increases. *)
Theorem full_finalize_accounting :
  forall k st,
    fst_finalizable (full_finalize k st) =
      fst_finalizable st + get_frozen k (fst_frozen st)
    /\ get_frozen k (fst_frozen (full_finalize k st)) = 0.
Proof.
  intros k st. unfold full_finalize. simpl.
  split.
  - reflexivity.
  - unfold get_frozen. rewrite AddrMapFacts.add_eq_o by auto. reflexivity.
Qed.
