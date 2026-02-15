(** CLSTInvariants — Invariant definitions and ledger_sum helper lemmas.

    Defines:
    - [ledger_sum]: sum of all balances in the ledger
    - [conservation]: total_supply = ledger_sum(ledger)
    - [all_balances_nonneg]: all balances >= 0
    - [nonneg]: total_supply >= 0 /\ all_balances_nonneg
    - [well_formed]: conservation /\ nonneg

    Key helper lemma: [ledger_sum_add] showing how AddrMap.add
    affects the fold. *)

From Stdlib Require Import ZArith List Lia.
From Stdlib Require Import FMapList OrderedTypeEx FMapFacts.
From CLSTSpec Require Import CLSTTypes.

Open Scope Z_scope.

Module AddrMapFacts := WFacts_fun Nat_as_OT AddrMap.
Module AddrMapProps := WProperties_fun Nat_as_OT AddrMap.

(** ========== Ledger sum ========== *)

(** [ledger_sum l] is the sum of all values in the ledger. *)
Definition ledger_sum (l : ledger) : Z :=
  AddrMap.fold (fun _ bal acc => acc + bal) l 0.

(** ========== Invariant definitions ========== *)

Definition conservation (st : storage) : Prop :=
  st_total_supply st = ledger_sum (st_ledger st).

Definition all_balances_nonneg (st : storage) : Prop :=
  forall addr, 0 <= get_balance addr (st_ledger st).

Definition nonneg (st : storage) : Prop :=
  0 <= st_total_supply st /\ all_balances_nonneg st.

Definition well_formed (st : storage) : Prop :=
  conservation st /\ nonneg st.

(** ========== Helper lemmas about ledger_sum ========== *)

(** The fold underlying ledger_sum is a transpose of Z.add.
    This follows from the properties of FMapList's sorted representation
    and the commutativity/associativity of Z.add. *)
Lemma fold_add_transpose :
  forall k v (m : ledger) acc,
    ~ AddrMap.In k m ->
    AddrMap.fold (fun _ bal a => a + bal) (AddrMap.add k v m) acc =
    AddrMap.fold (fun _ bal a => a + bal) m acc + v.
Proof.
  intros k v m acc Hnotin.
  set (f := fun (_:AddrMap.key) (bal:Z) (a:Z) => a + bal).
  assert (Hf_compat : Proper (eq ==> eq ==> eq ==> eq) f).
  { unfold f. repeat intro. subst. reflexivity. }
  assert (Hf_trans : AddrMapProps.transpose_neqkey eq f).
  { unfold AddrMapProps.transpose_neqkey, f. intros. lia. }
  pose proof (@AddrMapProps.fold_add amount Z eq eq_equivalence f
              Hf_compat Hf_trans m k v acc Hnotin) as H.
  unfold f in H. exact H.
Qed.

(** Equal maps have equal ledger sums. *)
Lemma ledger_sum_Equal :
  forall l1 l2 : ledger,
    AddrMap.Equal l1 l2 ->
    ledger_sum l1 = ledger_sum l2.
Proof.
  intros l1 l2 Heq.
  unfold ledger_sum.
  set (f := fun (_:AddrMap.key) (bal:Z) (a:Z) => a + bal).
  assert (Hf_compat : Proper (eq ==> eq ==> eq ==> eq) f).
  { unfold f. repeat intro. subst. reflexivity. }
  assert (Hf_trans : AddrMapProps.transpose_neqkey eq f).
  { unfold AddrMapProps.transpose_neqkey, f. intros. lia. }
  apply (@AddrMapProps.fold_Equal amount Z eq eq_equivalence f
         Hf_compat Hf_trans l1 l2 0 Heq).
Qed.

(** A key is not in its own removal. *)
Lemma not_in_remove :
  forall k (l : ledger),
    ~ AddrMap.In k (AddrMap.remove k l).
Proof.
  intros k l [v Hv].
  apply AddrMapFacts.remove_mapsto_iff in Hv.
  destruct Hv as [Hne _]. apply Hne. reflexivity.
Qed.

(** A map with key k mapping to v equals (add k v (remove k m)). *)
Lemma equal_add_remove :
  forall k v (l : ledger),
    AddrMap.find k l = Some v ->
    AddrMap.Equal l (AddrMap.add k v (AddrMap.remove k l)).
Proof.
  intros k v l Hfind k'.
  destruct (Nat.eq_dec k' k) as [Heq|Hne].
  - subst k'. rewrite AddrMapFacts.add_eq_o by auto. exact Hfind.
  - rewrite AddrMapFacts.add_neq_o by auto.
    rewrite AddrMapFacts.remove_neq_o by auto. reflexivity.
Qed.

(** add k v l is Equal to add k v (remove k l). *)
Lemma equal_add_add_remove :
  forall k v (l : ledger),
    AddrMap.Equal (AddrMap.add k v l) (AddrMap.add k v (AddrMap.remove k l)).
Proof.
  intros k v l k'.
  destruct (Nat.eq_dec k' k) as [Heq|Hne].
  - subst k'. rewrite !AddrMapFacts.add_eq_o by auto. reflexivity.
  - rewrite !AddrMapFacts.add_neq_o by auto.
    rewrite AddrMapFacts.remove_neq_o by auto. reflexivity.
Qed.

(** When updating an existing key, ledger_sum changes by the delta. *)
Lemma ledger_sum_add_existing :
  forall k old_val new_val (l : ledger),
    AddrMap.find k l = Some old_val ->
    ledger_sum (AddrMap.add k new_val l) =
    ledger_sum l - old_val + new_val.
Proof.
  intros k old_val new_val l Hfind.
  assert (Hnotin : ~ AddrMap.In k (AddrMap.remove k l)).
  { apply not_in_remove. }
  (* Rewrite LHS: add k new_val l = add k new_val (remove k l) *)
  rewrite (ledger_sum_Equal _ _ (equal_add_add_remove k new_val l)).
  (* Rewrite RHS: l = add k old_val (remove k l) *)
  rewrite (ledger_sum_Equal l _ (equal_add_remove k old_val l Hfind)).
  (* Now both sides have the form: fold f (add k _ (remove k l)) 0 *)
  unfold ledger_sum.
  rewrite fold_add_transpose by exact Hnotin.
  rewrite fold_add_transpose by exact Hnotin.
  lia.
Qed.

(** When adding a key that does not exist, ledger_sum increases by the value. *)
Lemma ledger_sum_add_new :
  forall addr val l,
    ~ AddrMap.In addr l ->
    ledger_sum (AddrMap.add addr val l) = ledger_sum l + val.
Proof.
  intros addr val l Hnotin.
  unfold ledger_sum.
  apply fold_add_transpose. exact Hnotin.
Qed.

(** General lemma: ledger_sum after add = ledger_sum - old_balance + new_value. *)
Lemma ledger_sum_add :
  forall k v (l : ledger),
    ledger_sum (AddrMap.add k v l) = ledger_sum l - get_balance k l + v.
Proof.
  intros k v l.
  destruct (AddrMap.find k l) as [old|] eqn:Hfind.
  - (* k already in l *)
    rewrite ledger_sum_add_existing with (old_val := old) by exact Hfind.
    unfold get_balance. rewrite Hfind. lia.
  - (* k not in l *)
    assert (Hnotin : ~ AddrMap.In k l).
    { intro Hin. destruct Hin as [v' Hv'].
      apply AddrMap.find_1 in Hv'. rewrite Hv' in Hfind. discriminate. }
    rewrite ledger_sum_add_new by exact Hnotin.
    unfold get_balance. rewrite Hfind. lia.
Qed.

(** [get_balance] returns 0 for keys not in the map. *)
Lemma get_balance_not_in :
  forall addr l,
    ~ AddrMap.In addr l ->
    get_balance addr l = 0.
Proof.
  intros addr l Hnotin.
  unfold get_balance.
  destruct (AddrMap.find addr l) eqn:Hfind.
  - exfalso. apply Hnotin. exists a. apply AddrMap.find_2. exact Hfind.
  - reflexivity.
Qed.

(** [get_balance] after [AddrMap.add] at the same key. *)
Lemma get_balance_add_same :
  forall addr val l,
    get_balance addr (AddrMap.add addr val l) = val.
Proof.
  intros addr val l.
  unfold get_balance.
  rewrite AddrMapFacts.add_eq_o; auto.
Qed.

(** [get_balance] after [AddrMap.add] at a different key. *)
Lemma get_balance_add_other :
  forall addr addr' val l,
    addr <> addr' ->
    get_balance addr (AddrMap.add addr' val l) = get_balance addr l.
Proof.
  intros addr addr' val l Hne.
  unfold get_balance.
  rewrite AddrMapFacts.add_neq_o; auto.
Qed.

(** Helper: fold_left with shifted initial accumulator. *)
Lemma fold_left_add_shift :
  forall (xs : list (AddrMap.key * Z)) init delta,
    fold_left (fun a ke => a + snd ke) xs (init + delta) =
    fold_left (fun a ke => a + snd ke) xs init + delta.
Proof.
  intros xs. induction xs as [|[k v] rest IH]; intros init delta; simpl.
  - reflexivity.
  - replace (init + delta + v) with (init + v + delta) by lia.
    apply IH.
Qed.

(** Helper: fold_left over nonneg elements starting from nonneg acc is nonneg. *)
Lemma fold_left_nonneg :
  forall (xs : list (AddrMap.key * Z)) init,
    0 <= init ->
    (forall k v, InA (@AddrMap.eq_key_elt _) (k, v) xs -> 0 <= v) ->
    0 <= fold_left (fun a ke => a + snd ke) xs init.
Proof.
  intros xs. induction xs as [|[k v] rest IH]; intros init Hinit Hall; simpl.
  - exact Hinit.
  - apply IH.
    + assert (Hv : 0 <= v).
      { apply (Hall k v). constructor. red. simpl. split; reflexivity. }
      lia.
    + intros k' v' Hin. apply (Hall k' v'). constructor 2. exact Hin.
Qed.

(** If all balances are nonneg, ledger_sum is nonneg. *)
Lemma ledger_sum_nonneg :
  forall (l : ledger),
    (forall addr, 0 <= get_balance addr l) ->
    0 <= ledger_sum l.
Proof.
  intros l Hnonneg.
  unfold ledger_sum.
  rewrite AddrMap.fold_1.
  apply fold_left_nonneg.
  - lia.
  - intros k v Hin.
    apply AddrMap.elements_2 in Hin.
    assert (Hfind : AddrMap.find k l = Some v) by (apply AddrMap.find_1; exact Hin).
    specialize (Hnonneg k). unfold get_balance in Hnonneg.
    rewrite Hfind in Hnonneg. exact Hnonneg.
Qed.

(** ledger_sum >= any individual balance. *)
Lemma ledger_sum_ge_balance :
  forall addr (l : ledger),
    (forall a, 0 <= get_balance a l) ->
    get_balance addr l <= ledger_sum l.
Proof.
  intros addr l Hnonneg.
  destruct (AddrMap.find addr l) as [v|] eqn:Hfind.
  - (* addr is in l: decompose l = add addr v (remove addr l) *)
    assert (Heq : AddrMap.Equal l (AddrMap.add addr v (AddrMap.remove addr l))).
    { apply equal_add_remove. exact Hfind. }
    rewrite (ledger_sum_Equal l _ Heq).
    assert (Hnotin : ~ AddrMap.In addr (AddrMap.remove addr l)).
    { apply not_in_remove. }
    unfold ledger_sum.
    rewrite fold_add_transpose by exact Hnotin.
    unfold get_balance. rewrite Hfind.
    (* Goal: v <= fold f (remove addr l) 0 + v *)
    (* Suffices: 0 <= fold f (remove addr l) 0 *)
    assert (Hnn_rem : 0 <= AddrMap.fold (fun _ bal a => a + bal) (AddrMap.remove addr l) 0).
    { change (0 <= ledger_sum (AddrMap.remove addr l)).
      apply ledger_sum_nonneg.
      intros a. unfold get_balance.
      destruct (AddrMap.find a (AddrMap.remove addr l)) as [w|] eqn:Hfr.
      - destruct (Nat.eq_dec a addr) as [Hsame|Hdiff].
        + subst a. exfalso. apply Hnotin. exists w.
          apply AddrMap.find_2. exact Hfr.
        + specialize (Hnonneg a). unfold get_balance in Hnonneg.
          rewrite AddrMapFacts.remove_neq_o in Hfr by auto.
          rewrite Hfr in Hnonneg. exact Hnonneg.
      - lia. }
    lia.
  - (* addr not in l: balance is 0 *)
    unfold get_balance. rewrite Hfind.
    apply ledger_sum_nonneg. exact Hnonneg.
Qed.

(** The empty ledger has sum 0. *)
Lemma ledger_sum_empty :
  ledger_sum (AddrMap.empty amount) = 0.
Proof.
  unfold ledger_sum.
  rewrite AddrMapProps.fold_Empty; auto.
  apply AddrMap.empty_1.
Qed.

(** The initial storage is well-formed. *)
Lemma initial_well_formed :
  well_formed (mkStorage (AddrMap.empty amount) 0).
Proof.
  unfold well_formed, conservation, nonneg, all_balances_nonneg. simpl.
  split; [|split].
  - (* conservation: 0 = ledger_sum empty *)
    symmetry. apply ledger_sum_empty.
  - (* 0 <= 0 *) lia.
  - (* all balances nonneg *)
    intros addr. unfold get_balance.
    rewrite AddrMapFacts.empty_o. lia.
Qed.
