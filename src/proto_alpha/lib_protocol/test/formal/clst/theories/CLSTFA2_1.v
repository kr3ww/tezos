(** CLSTFA2_1 — Formal proof of FA2.1 (TZIP-26) compliance for the CLST contract.

    This file defines a [FA2_1_compliant] record capturing the key FA2.1
    properties and proves [clst_is_fa2_1_compliant] — that every
    well-formed CLST state satisfies all FA2.1 requirements.

    Properties proved (zero Admitted):
    P1 — Transfer fails without permission (ErrFA2NotOperator)
    P2 — Transfer correctly debits from_ and credits to_ (when from_ ≠ to_)
    P3 — Finite allowance is exactly decremented by the transferred amount
    P4 — Infinite operator can always transfer given sufficient balance
    P5 — update_operator correctly sets/clears operator entries
    P6 — Ticket round-trip (export then import restores observable balances
         and ticket count)
    P7 — Total supply is unchanged by transfer
    P8 — Non-negativity of all numeric fields is preserved by transfer

    Notes on the exact formulations chosen:
    - P1 requires txd_token_id dest = clst_token_id to reach the allowance
      check (otherwise ErrFA2TokenUndefined fires first).
    - P2 requires from_ ≠ to_ (self-transfers with amount > 0 leave the
      balance unchanged due to credit cancelling debit).
    - P6 is stated as get_balance equality (extensional) rather than
      structural map equality, because export+import both issue AddrMap.add
      calls that may add addr→0 entries absent from the original map. *)

From Stdlib Require Import ZArith List Lia Bool.
From Stdlib Require Import FMapList OrderedTypeEx FMapFacts.
From CLSTSpec Require Import CLSTTypes CLSTContract CLSTFullTypes
                             CLSTFullContract CLSTInvariants CLSTFullProofs.
Import ListNotations.

Open Scope Z_scope.

(** ================================================================= *)
(** Auxiliary lemmas about get_allowance / set_allowance              *)
(** ================================================================= *)

(** [get_allowance owner spender] after [set_allowance owner spender (Some av)]
    returns [Some av]. *)
Lemma get_allowance_set_same :
  forall owner spender av (ops : operators_table),
    get_allowance owner spender (set_allowance owner spender (Some av) ops) =
    Some av.
Proof.
  intros owner spender av ops.
  unfold get_allowance, set_allowance.
  rewrite AddrMapFacts.add_eq_o by auto.
  rewrite AddrMapFacts.add_eq_o by auto.
  reflexivity.
Qed.

(** [get_allowance owner spender] after [set_allowance owner spender None]
    returns [None]. *)
Lemma get_allowance_set_none :
  forall owner spender (ops : operators_table),
    get_allowance owner spender (set_allowance owner spender None ops) = None.
Proof.
  intros owner spender ops.
  unfold get_allowance, set_allowance.
  rewrite AddrMapFacts.add_eq_o by auto.
  rewrite AddrMapFacts.remove_eq_o by auto.
  reflexivity.
Qed.

(** When check_and_consume_allowance succeeds with a finite allowance,
    the resulting allowance for (from_, sender) is (Some (Some (a - amount))). *)
Lemma check_and_consume_finite_allowance_result :
  forall sender from_ amount st st' a,
    Nat.eqb sender from_ = false ->
    get_allowance from_ sender (fst_allowances st) = Some (Some a) ->
    a >= amount ->
    check_and_consume_allowance sender from_ amount st = inl st' ->
    get_allowance from_ sender (fst_allowances st') = Some (Some (a - amount)).
Proof.
  intros sender from_ amount st st' a Hne Hav Ha Hcheck.
  unfold check_and_consume_allowance in Hcheck.
  rewrite Hne in Hcheck.
  rewrite Hav in Hcheck.
  assert (Halt : (a <? amount) = false).
  { apply Z.ltb_ge. lia. }
  rewrite Halt in Hcheck.
  injection Hcheck as Hst'. subst st'.
  simpl.
  apply get_allowance_set_same.
Qed.

(** ================================================================= *)
(** P1 — Transfer fails without permission                            *)
(** ================================================================= *)

(** When sender ≠ from_ and no allowance exists, the transfer returns
    ErrFA2NotOperator.  The token_id precondition ensures the token-id
    guard does not fire first. *)
Theorem transfer_no_permission_fails :
  forall sender from_ dest st,
    Nat.eqb sender from_ = false ->
    get_allowance from_ sender (fst_allowances st) = None ->
    txd_token_id dest = clst_token_id ->
    execute_one_full_transfer sender from_ dest st = inr ErrFA2NotOperator.
Proof.
  intros sender from_ dest st Hne Hnone Htok.
  unfold execute_one_full_transfer.
  assert (Hnegb : negb (Nat.eqb (txd_token_id dest) clst_token_id) = false).
  { rewrite Htok. unfold clst_token_id. simpl. reflexivity. }
  rewrite Hnegb.
  unfold bind, check_and_consume_allowance.
  rewrite Hne.
  rewrite Hnone.
  reflexivity.
Qed.

(** ================================================================= *)
(** P2 — Transfer correctly debits from_ and credits to_             *)
(** ================================================================= *)

(** When from_ ≠ to_, a successful transfer decreases from_'s balance
    by txd_amount dest. *)
Theorem transfer_balance_debit :
  forall sender from_ dest st st',
    from_ <> txd_to dest ->
    execute_one_full_transfer sender from_ dest st = inl st' ->
    get_balance from_ (fst_ledger st') =
      get_balance from_ (fst_ledger st) - txd_amount dest.
Proof.
  intros sender from_ dest st st' Hne Hexec.
  unfold execute_one_full_transfer, bind in Hexec.
  destruct (negb (Nat.eqb (txd_token_id dest) clst_token_id)) eqn:Htok;
    [discriminate|].
  destruct (check_and_consume_allowance sender from_ (txd_amount dest) st)
    as [st_mid|e] eqn:Hcheck; simpl in Hexec; [|discriminate].
  destruct (get_balance from_ (fst_ledger st_mid) <? txd_amount dest) eqn:Hbal;
    simpl in Hexec; [discriminate|].
  injection Hexec as Hst'. subst st'.
  apply check_and_consume_preserves_ledger in Hcheck as [Hled _].
  simpl.
  set (amount := txd_amount dest).
  set (to_ := txd_to dest).
  set (bal_from := get_balance from_ (fst_ledger st_mid)).
  set (ledger1 := AddrMap.add from_ (bal_from - amount) (fst_ledger st_mid)).
  (* get_balance from_ (add to_ _ ledger1) = get_balance from_ ledger1 since from_ ≠ to_ *)
  rewrite get_balance_add_other by exact Hne.
  unfold ledger1.
  rewrite get_balance_add_same.
  unfold bal_from.
  rewrite Hled.
  reflexivity.
Qed.

(** When from_ ≠ to_, a successful transfer increases to_'s balance
    by txd_amount dest. *)
Theorem transfer_balance_credit :
  forall sender from_ dest st st',
    from_ <> txd_to dest ->
    execute_one_full_transfer sender from_ dest st = inl st' ->
    get_balance (txd_to dest) (fst_ledger st') =
      get_balance (txd_to dest) (fst_ledger st) + txd_amount dest.
Proof.
  intros sender from_ dest st st' Hne Hexec.
  unfold execute_one_full_transfer, bind in Hexec.
  destruct (negb (Nat.eqb (txd_token_id dest) clst_token_id)) eqn:Htok;
    [discriminate|].
  destruct (check_and_consume_allowance sender from_ (txd_amount dest) st)
    as [st_mid|e] eqn:Hcheck; simpl in Hexec; [|discriminate].
  destruct (get_balance from_ (fst_ledger st_mid) <? txd_amount dest) eqn:Hbal;
    simpl in Hexec; [discriminate|].
  injection Hexec as Hst'. subst st'.
  apply check_and_consume_preserves_ledger in Hcheck as [Hled _].
  simpl.
  set (amount := txd_amount dest).
  set (to_ := txd_to dest).
  set (bal_from := get_balance from_ (fst_ledger st_mid)).
  set (new_bal_from := bal_from - amount).
  set (ledger1 := AddrMap.add from_ new_bal_from (fst_ledger st_mid)).
  set (bal_to := get_balance to_ ledger1).
  set (new_bal_to := bal_to + amount).
  rewrite get_balance_add_same.
  unfold new_bal_to, bal_to, ledger1.
  rewrite get_balance_add_other by (exact (fun H => Hne (eq_sym H))).
  rewrite Hled.
  reflexivity.
Qed.

(** ================================================================= *)
(** P3 — Finite allowance is exactly decremented                      *)
(** ================================================================= *)

Theorem transfer_consumes_allowance :
  forall sender from_ dest st st' a,
    Nat.eqb sender from_ = false ->
    get_allowance from_ sender (fst_allowances st) = Some (Some a) ->
    a >= txd_amount dest ->
    txd_token_id dest = clst_token_id ->
    get_balance from_ (fst_ledger st) >= txd_amount dest ->
    execute_one_full_transfer sender from_ dest st = inl st' ->
    get_allowance from_ sender (fst_allowances st') =
      Some (Some (a - txd_amount dest)).
Proof.
  intros sender from_ dest st st' a Hne Hav Ha Htok Hbal Hexec.
  unfold execute_one_full_transfer, bind in Hexec.
  assert (Hnegb : negb (Nat.eqb (txd_token_id dest) clst_token_id) = false).
  { rewrite Htok. unfold clst_token_id. simpl. reflexivity. }
  rewrite Hnegb in Hexec.
  destruct (check_and_consume_allowance sender from_ (txd_amount dest) st)
    as [st_mid|e] eqn:Hcheck; simpl in Hexec; [|discriminate].
  pose proof (check_and_consume_finite_allowance_result
    sender from_ (txd_amount dest) st st_mid a Hne Hav Ha Hcheck)
    as Hav_mid.
  destruct (get_balance from_ (fst_ledger st_mid) <? txd_amount dest) eqn:Hbaltoo;
    simpl in Hexec; [discriminate|].
  injection Hexec as Hst'. subst st'.
  simpl.
  exact Hav_mid.
Qed.

(** ================================================================= *)
(** P4 — Infinite operator can always transfer given sufficient balance *)
(** ================================================================= *)

Theorem operator_transfer_succeeds :
  forall sender from_ dest st,
    get_allowance from_ sender (fst_allowances st) = Some None ->
    get_balance from_ (fst_ledger st) >= txd_amount dest ->
    txd_token_id dest = clst_token_id ->
    txd_amount dest >= 0 ->
    exists st', execute_one_full_transfer sender from_ dest st = inl st'.
Proof.
  intros sender from_ dest st Hav Hbal Htok Hamt.
  unfold execute_one_full_transfer, bind.
  assert (Hnegb : negb (Nat.eqb (txd_token_id dest) clst_token_id) = false).
  { rewrite Htok. unfold clst_token_id. simpl. reflexivity. }
  rewrite Hnegb.
  unfold check_and_consume_allowance.
  destruct (Nat.eqb sender from_) eqn:Heq.
  - (* sender = from_: self-transfer always permitted *)
    simpl.
    assert (Hbaltoo : (get_balance from_ (fst_ledger st) <? txd_amount dest) = false).
    { apply Z.ltb_ge. lia. }
    rewrite Hbaltoo. simpl.
    eexists. reflexivity.
  - (* sender ≠ from_: infinite operator entry found *)
    rewrite Hav. simpl.
    assert (Hbaltoo : (get_balance from_ (fst_ledger st) <? txd_amount dest) = false).
    { apply Z.ltb_ge. lia. }
    rewrite Hbaltoo. simpl.
    eexists. reflexivity.
Qed.

(** ================================================================= *)
(** P5 — update_operator correctly sets/clears entries                *)
(** ================================================================= *)

Theorem update_operator_add_correct :
  forall owner spender st,
    get_allowance owner spender
      (fst_allowances (full_update_operator owner spender true st)) = Some None.
Proof.
  intros owner spender st.
  unfold full_update_operator. simpl.
  apply get_allowance_set_same.
Qed.

Theorem update_operator_remove_correct :
  forall owner spender st,
    get_allowance owner spender
      (fst_allowances (full_update_operator owner spender false st)) = None.
Proof.
  intros owner spender st.
  unfold full_update_operator. simpl.
  apply get_allowance_set_none.
Qed.

(** ================================================================= *)
(** P6 — Ticket round-trip                                            *)
(** ================================================================= *)

(** Export followed by import at the same address and amount restores the
    observable ledger (all get_balance values) and the ticket count.

    Note: we use get_balance equality rather than structural map equality
    because both export and import issue AddrMap.add calls.  When the
    address was absent from the original ledger and amount = 0 the structural
    maps differ (one has an explicit addr→0 entry), but the observable
    balances are identical. *)
Theorem export_import_roundtrip :
  forall sender addr amount st st' st'',
    full_export_ticket sender addr amount st = inl st' ->
    full_import_ticket addr amount st' = inl st'' ->
    (forall a, get_balance a (fst_ledger st'') = get_balance a (fst_ledger st)) /\
    fst_tickets st'' = fst_tickets st.
Proof.
  intros sender addr amount st st' st'' Hexport Himport.
  (* Unfold export *)
  unfold full_export_ticket, bind in Hexport.
  destruct (check_and_consume_allowance sender addr amount st)
    as [st_mid|e] eqn:Hcheck; simpl in Hexport; [|discriminate].
  destruct (get_balance addr (fst_ledger st_mid) <? amount) eqn:Hbaltoo;
    simpl in Hexport; [discriminate|].
  injection Hexport as Hst'. subst st'.
  apply check_and_consume_preserves_ledger in Hcheck as [Hled [Hsup Htick]].
  apply Z.ltb_ge in Hbaltoo.
  (* After subst st', Himport : full_import_ticket addr amount
       (mkFullStorage (add addr (bal_mid-amount) ledger_mid) ... (tickets_mid + amount))
     = inl st''.
     Unfold to get the if-then-else. *)
  unfold full_import_ticket in Himport.
  simpl (fst_tickets _) in Himport.
  (* Now Himport has: if (fst_tickets st_mid + amount <? amount) then Err ... else ... *)
  destruct (fst_tickets st_mid + amount <? amount) eqn:Hticktoo.
  + discriminate.
  + injection Himport as Hst''. subst st''.
  split.
  - (* Balance round-trip: for each address a, balance is unchanged *)
    intros a.
    (* Name the intermediate ledger after export *)
    set (ledger_mid := fst_ledger st_mid).
    set (bal_mid := get_balance addr ledger_mid).
    set (ledger_exp := AddrMap.add addr (bal_mid - amount) ledger_mid).
    (* get_balance addr ledger_exp = bal_mid - amount *)
    assert (Hbal_exp : get_balance addr ledger_exp = bal_mid - amount).
    { unfold ledger_exp. apply get_balance_add_same. }
    (* The import result ledger is: add addr (get_balance addr ledger_exp + amount) ledger_exp *)
    (* Simplify get_balance addr ledger_exp to (bal_mid - amount) *)
    simpl (fst_ledger _).
    (* Goal should involve get_balance a of the import result ledger *)
    rewrite Hbal_exp.
    replace (bal_mid - amount + amount) with bal_mid by lia.
    (* Now goal: get_balance a (AddrMap.add addr bal_mid ledger_exp) =
                 get_balance a (fst_ledger st)
       Rewrite RHS using Hled: fst_ledger st_mid = fst_ledger st *)
    destruct (Nat.eq_dec a addr) as [Heq|Hne].
    * subst a.
      rewrite get_balance_add_same.
      unfold bal_mid, ledger_mid. rewrite Hled. reflexivity.
    * rewrite get_balance_add_other by exact Hne.
      unfold ledger_exp.
      rewrite get_balance_add_other by exact Hne.
      unfold ledger_mid. rewrite Hled. reflexivity.
  - (* Ticket count round-trip *)
    simpl (fst_tickets _). lia.
Qed.

(** ================================================================= *)
(** P7 — Total supply unchanged by transfer                           *)
(** ================================================================= *)

Theorem transfer_preserves_total_supply :
  forall sender from_ dest st st',
    execute_one_full_transfer sender from_ dest st = inl st' ->
    fst_total_supply st' = fst_total_supply st.
Proof.
  intros sender from_ dest st st' Hexec.
  apply execute_one_full_transfer_preserves_supply_and_tickets in Hexec.
  tauto.
Qed.

(** ================================================================= *)
(** P8 — Non-negativity preserved by transfer                         *)
(** ================================================================= *)

Theorem transfer_preserves_nonneg :
  forall sender from_ dest st st',
    full_nonneg st ->
    0 <= txd_amount dest ->
    execute_one_full_transfer sender from_ dest st = inl st' ->
    full_nonneg st'.
Proof.
  intros sender from_ dest st st' Hnn Hamt_nn Hexec.
  unfold execute_one_full_transfer, bind in Hexec.
  destruct (negb (Nat.eqb (txd_token_id dest) clst_token_id)) eqn:Htok;
    [discriminate|].
  destruct (check_and_consume_allowance sender from_ (txd_amount dest) st)
    as [st_mid|e] eqn:Hcheck; simpl in Hexec; [|discriminate].
  destruct (get_balance from_ (fst_ledger st_mid) <? txd_amount dest) eqn:Hbal;
    simpl in Hexec; [discriminate|].
  injection Hexec as Hst'. subst st'.
  apply check_and_consume_preserves_nonneg in Hcheck as Hnn_mid; [|exact Hnn].
  apply Z.ltb_ge in Hbal.
  destruct Hnn_mid as [HS [HL [Hbalnn [Hfrz [HE Htick]]]]].
  unfold full_nonneg, full_balances_nonneg. simpl.
  repeat split; try assumption.
  (* Prove: forall a, 0 <= get_balance a ledger2
     where ledger2 = add to_ new_bal_to (add from_ new_bal_from ledger_mid)
     new_bal_from = bal_from - amount  (>= 0 since bal_from >= amount >= 0)
     new_bal_to   = get_balance to_ ledger1 + amount (>= 0 since amount >= 0) *)
  intros a.
  remember (txd_amount dest) as amount eqn:Hamount.
  remember (txd_to dest) as to_ eqn:Hto_.
  remember (get_balance from_ (fst_ledger st_mid)) as bal_from eqn:Hbal_from.
  remember (bal_from - amount) as new_bal_from eqn:Hnbf.
  remember (AddrMap.add from_ new_bal_from (fst_ledger st_mid)) as ledger1 eqn:Hl1.
  remember (get_balance to_ ledger1) as bal_to eqn:Hbal_to.
  remember (bal_to + amount) as new_bal_to eqn:Hnbt.
  (* After remember, all occurrences of txd_amount dest are replaced by amount
     in both goal and hypotheses. So Hamt_nn : 0 <= amount already.
     Similarly Hbal : amount <= bal_from. *)
  pose proof (Hbalnn to_) as Hbal_to_nn.
  destruct (Nat.eq_dec a to_) as [Hato|Hane].
  - subst a.
    rewrite get_balance_add_same.
    rewrite Hnbt, Hbal_to, Hl1.
    destruct (Nat.eq_dec to_ from_) as [Htf|Htf].
    + rewrite Htf. rewrite get_balance_add_same. rewrite Hnbf.
      (* goal: 0 <= (bal_from - amount) + amount = bal_from; Hbal says bal_from >= amount *)
      lia.
    + rewrite get_balance_add_other by exact Htf.
      (* goal: 0 <= get_balance to_ (fst_ledger st_mid) + amount *)
      lia.
  - rewrite get_balance_add_other by exact Hane.
    rewrite Hl1.
    destruct (Nat.eq_dec a from_) as [Haf|Haf].
    + subst a. rewrite get_balance_add_same. rewrite Hnbf.
      (* goal: 0 <= bal_from - amount; Hbal says get_balance from_ ... >= txd_amount dest *)
      lia.
    + rewrite get_balance_add_other by exact Haf.
      apply Hbalnn.
Qed.

(** ================================================================= *)
(** FA2_1_compliant record                                             *)
(** ================================================================= *)

Record FA2_1_compliant (st : full_storage) : Prop := mkFA2_1_compliant {
  (** P1: Transfer fails when sender has no permission and token_id is valid *)
  fa2_no_permission_fails :
    forall sender from_ dest,
      Nat.eqb sender from_ = false ->
      get_allowance from_ sender (fst_allowances st) = None ->
      txd_token_id dest = clst_token_id ->
      execute_one_full_transfer sender from_ dest st = inr ErrFA2NotOperator ;

  (** P2a: Transfer debits from_ (when from_ ≠ to_) *)
  fa2_transfer_debit :
    forall sender from_ dest st',
      from_ <> txd_to dest ->
      execute_one_full_transfer sender from_ dest st = inl st' ->
      get_balance from_ (fst_ledger st') =
        get_balance from_ (fst_ledger st) - txd_amount dest ;

  (** P2b: Transfer credits to_ (when from_ ≠ to_) *)
  fa2_transfer_credit :
    forall sender from_ dest st',
      from_ <> txd_to dest ->
      execute_one_full_transfer sender from_ dest st = inl st' ->
      get_balance (txd_to dest) (fst_ledger st') =
        get_balance (txd_to dest) (fst_ledger st) + txd_amount dest ;

  (** P3: Finite allowance is exactly decremented *)
  fa2_allowance_consumed :
    forall sender from_ dest st' a,
      Nat.eqb sender from_ = false ->
      get_allowance from_ sender (fst_allowances st) = Some (Some a) ->
      a >= txd_amount dest ->
      txd_token_id dest = clst_token_id ->
      get_balance from_ (fst_ledger st) >= txd_amount dest ->
      execute_one_full_transfer sender from_ dest st = inl st' ->
      get_allowance from_ sender (fst_allowances st') =
        Some (Some (a - txd_amount dest)) ;

  (** P4: Infinite operator can always transfer given sufficient balance *)
  fa2_operator_transfer :
    forall sender from_ dest,
      get_allowance from_ sender (fst_allowances st) = Some None ->
      get_balance from_ (fst_ledger st) >= txd_amount dest ->
      txd_token_id dest = clst_token_id ->
      txd_amount dest >= 0 ->
      exists st', execute_one_full_transfer sender from_ dest st = inl st' ;

  (** P5a: update_operator add sets infinite operator entry *)
  fa2_operator_add :
    forall owner spender,
      get_allowance owner spender
        (fst_allowances (full_update_operator owner spender true st)) = Some None ;

  (** P5b: update_operator remove clears the entry *)
  fa2_operator_remove :
    forall owner spender,
      get_allowance owner spender
        (fst_allowances (full_update_operator owner spender false st)) = None ;

  (** P6: Ticket round-trip preserves all observable balances and ticket count *)
  fa2_ticket_roundtrip :
    forall sender addr amount st' st'',
      full_export_ticket sender addr amount st = inl st' ->
      full_import_ticket addr amount st' = inl st'' ->
      (forall a, get_balance a (fst_ledger st'') = get_balance a (fst_ledger st)) /\
      fst_tickets st'' = fst_tickets st ;

  (** P7: Transfer preserves total supply *)
  fa2_supply_invariant :
    forall sender from_ dest st',
      execute_one_full_transfer sender from_ dest st = inl st' ->
      fst_total_supply st' = fst_total_supply st ;

  (** P8: All numeric fields are non-negative *)
  fa2_nonneg : full_nonneg st ;
}.

(** ================================================================= *)
(** Main theorem: every well-formed CLST state is FA2.1 compliant     *)
(** ================================================================= *)

Theorem clst_is_fa2_1_compliant :
  forall st, full_well_formed st -> FA2_1_compliant st.
Proof.
  intros st Hwf.
  destruct Hwf as [Hcons [Hnn Hzsf]].
  constructor.
  - (* P1: no permission fails *)
    intros sender from_ dest Hne Hnone Htok.
    apply transfer_no_permission_fails; assumption.
  - (* P2a: debit when from_ ≠ to_ *)
    intros sender from_ dest st' Hfne Hexec.
    eapply transfer_balance_debit; eassumption.
  - (* P2b: credit when from_ ≠ to_ *)
    intros sender from_ dest st' Hfne Hexec.
    eapply transfer_balance_credit; eassumption.
  - (* P3: finite allowance consumed *)
    intros sender from_ dest st' a Hne Hav Ha Htok Hbal Hexec.
    eapply transfer_consumes_allowance; eassumption.
  - (* P4: infinite operator transfer always succeeds *)
    intros sender from_ dest Hav Hbal Htok Hamt.
    eapply operator_transfer_succeeds; eassumption.
  - (* P5a: add operator *)
    intros owner spender.
    apply update_operator_add_correct.
  - (* P5b: remove operator *)
    intros owner spender.
    apply update_operator_remove_correct.
  - (* P6: ticket round-trip *)
    intros sender addr amount st' st'' Hexport Himport.
    eapply export_import_roundtrip; eassumption.
  - (* P7: total supply unchanged by transfer *)
    intros sender from_ dest st' Hexec.
    eapply transfer_preserves_total_supply; eassumption.
  - (* P8: non-negativity *)
    exact Hnn.
Qed.
