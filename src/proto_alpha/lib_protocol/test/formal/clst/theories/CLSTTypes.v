(** CLSTTypes — Abstract model of the Canonical LST (sTEZ) contract.

    Models five transitions from whitepaper §2 and the protocol implementation
    in script_native.ml / clst_contract_storage.ml:

      T1 Deposit   : ledger[addr] += amount; total_supply += amount
      T2 Reward    : staking_ledger += reward  (external; CLST state unchanged)
      T3 Redeem    : ledger[addr] -= amount; supply -= amount; frozen[cycle] += amount
      T4 Finalize  : finalizable += frozen[k]; frozen[k] := 0
      T5 Slash     : staking_ledger -= penalty  (model only; not yet in protocol)
      FA2.1 Transfer : ledger[from] -= amount; ledger[to] += amount; supply unchanged

    Supply conservation invariant: ledger_sum(ledger) = total_supply
*)

From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   Addresses and ledger
   ========================================================================= *)

Definition address := Z.

(** Association list ledger: (address, balance) pairs. *)
Definition ledger := list (address * Z).

Fixpoint ledger_get (l : ledger) (a : address) : Z :=
  match l with
  | []           => 0
  | (k, v) :: t  => if Z.eqb k a then v else ledger_get t a
  end.

(** [ledger_set l a v] prepends [(a, v)] and removes all old [(a, _)] entries. *)
Definition ledger_set (l : ledger) (a : address) (v : Z) : ledger :=
  (a, v) :: filter (fun p => negb (Z.eqb (fst p) a)) l.

Lemma ledger_get_set_same : forall l a v,
    ledger_get (ledger_set l a v) a = v.
Proof.
  intros l a v. unfold ledger_set. simpl. rewrite Z.eqb_refl. reflexivity.
Qed.

Lemma ledger_get_set_other : forall l a b v,
    a <> b ->
    ledger_get (ledger_set l a v) b = ledger_get l b.
Proof.
  intros l a b v Hab.
  assert (Hne : Z.eqb a b = false) by (apply Z.eqb_neq; exact Hab).
  unfold ledger_set. simpl. rewrite Hne.
  induction l as [| [k w] t IH].
  - reflexivity.
  - simpl. destruct (Z.eqb k a) eqn:Hka.
    + apply Z.eqb_eq in Hka. subst. simpl. rewrite Hne. exact IH.
    + simpl. destruct (Z.eqb k b); [reflexivity | exact IH].
Qed.

(** Setting the same key twice collapses to a single entry. *)
Lemma ledger_set_twice : forall l a v1 v2,
    ledger_set (ledger_set l a v1) a v2 = ledger_set l a v2.
Proof.
  intros l a v1 v2. unfold ledger_set. simpl. rewrite Z.eqb_refl. simpl.
  f_equal.
  induction l as [| [k w] t IH].
  - reflexivity.
  - simpl. destruct (Z.eqb k a) eqn:Hka.
    + simpl. exact IH.
    + simpl. rewrite Hka. simpl. f_equal. exact IH.
Qed.

(* =========================================================================
   Ledger sum and conservation lemmas
   ========================================================================= *)

Definition ledger_sum (l : ledger) : Z :=
  fold_right (fun p acc => snd p + acc) 0 l.

Lemma ledger_get_notin_zero : forall l a,
    ~ In a (map fst l) -> ledger_get l a = 0.
Proof.
  intros l a Hni.
  induction l as [| [k v] t IH].
  - reflexivity.
  - simpl in Hni.
    assert (Hka : k <> a) by (intro Heq; apply Hni; left; exact Heq).
    assert (Hnt : ~ In a (map fst t)) by (intro Hin; apply Hni; right; exact Hin).
    simpl. apply Z.eqb_neq in Hka. rewrite Hka. apply IH. exact Hnt.
Qed.

Lemma ledger_sum_filter_remove : forall l a,
    NoDup (map fst l) ->
    ledger_sum (filter (fun p => negb (Z.eqb (fst p) a)) l) =
    ledger_sum l - ledger_get l a.
Proof.
  intros l a Hnd.
  induction l as [| [k v] t IH].
  - simpl. ring.
  - simpl in Hnd. inversion Hnd as [| ? ? Hni Hnd']. subst.
    simpl. destruct (Z.eqb k a) eqn:Hka.
    + apply Z.eqb_eq in Hka. subst. simpl.
      rewrite (IH Hnd').
      assert (H0 : ledger_get t a = 0)
        by (apply ledger_get_notin_zero; exact Hni).
      rewrite H0. ring.
    + simpl. rewrite (IH Hnd'). ring.
Qed.

Lemma ledger_sum_set_update : forall l a v_new,
    NoDup (map fst l) ->
    ledger_sum (ledger_set l a v_new) = ledger_sum l - ledger_get l a + v_new.
Proof.
  intros l a v_new Hnd.
  unfold ledger_set. simpl.
  rewrite ledger_sum_filter_remove; [ring | exact Hnd].
Qed.

(* =========================================================================
   NoDup preservation after ledger_set
   ========================================================================= *)

Lemma NoDup_map_fst_filter : forall (l : ledger) (f : address * Z -> bool),
    NoDup (map fst l) ->
    NoDup (map fst (filter f l)).
Proof.
  intros l f Hnd.
  induction l as [| [k v] t IH].
  - simpl. constructor.
  - simpl in Hnd. inversion Hnd as [| ? ? Hni Hnd']. subst.
    simpl. destruct (f (k, v)) eqn:Hf.
    + simpl. constructor.
      * intro Hin.
        apply in_map_iff in Hin.
        destruct Hin as [[k' v'] [Heq Hin']].
        simpl in Heq. subst.
        apply filter_In in Hin'. destruct Hin' as [Hin' _].
        apply Hni. apply in_map_iff. exists (k, v'). auto.
      * apply IH. exact Hnd'.
    + apply IH. exact Hnd'.
Qed.

Lemma NoDup_ledger_set : forall l a v,
    NoDup (map fst l) ->
    NoDup (map fst (ledger_set l a v)).
Proof.
  intros l a v Hnd.
  unfold ledger_set. simpl. constructor.
  - intro Hin.
    apply in_map_iff in Hin.
    destruct Hin as [[k w] [Heq Hin']].
    simpl in Heq. subst.
    apply filter_In in Hin'. destruct Hin' as [_ Hna].
    simpl in Hna. rewrite Z.eqb_refl in Hna. discriminate.
  - apply NoDup_map_fst_filter. exact Hnd.
Qed.

(* =========================================================================
   Non-negativity helpers
   ========================================================================= *)

Definition nonneg_ledger (l : ledger) : Prop :=
  forall k v, In (k, v) l -> 0 <= v.

Lemma nonneg_ledger_set : forall l a v_new,
    nonneg_ledger l ->
    0 <= v_new ->
    nonneg_ledger (ledger_set l a v_new).
Proof.
  intros l a v_new Hnn Hv k w Hin.
  unfold ledger_set in Hin. simpl in Hin.
  destruct Hin as [Heq | Hin'].
  - injection Heq as H1 H2. subst. exact Hv.
  - apply filter_In in Hin'. exact (Hnn k w (proj1 Hin')).
Qed.

Lemma ledger_get_nonneg : forall l a,
    nonneg_ledger l ->
    0 <= ledger_get l a.
Proof.
  intros l a Hnn.
  induction l as [| [k v] t IH].
  - simpl. lia.
  - simpl. destruct (Z.eqb k a) eqn:Hka.
    + apply Z.eqb_eq in Hka. subst.
      apply (Hnn a v). simpl. left. reflexivity.
    + apply IH. intros b w Hin. apply (Hnn b w). simpl. right. exact Hin.
Qed.

Lemma ledger_sum_nonneg : forall l,
    nonneg_ledger l ->
    0 <= ledger_sum l.
Proof.
  intros l Hnn.
  induction l as [| [k v] t IH].
  - simpl. lia.
  - simpl.
    assert (Hv : 0 <= v) by (apply (Hnn k v); simpl; left; reflexivity).
    assert (Ht : 0 <= ledger_sum t).
    { apply IH. intros a w Hin. apply (Hnn a w). simpl. right. exact Hin. }
    lia.
Qed.

(* =========================================================================
   CLST state
   ========================================================================= *)

(** Frozen deposits: maps cycle → amount still frozen. *)
Definition frozen_map := list (Z * Z).

(** The CLST token state: balances, supply, frozen by cycle, finalizable. *)
Record clst_state := {
  cs_ledger      : ledger;
  cs_supply      : Z;
  cs_frozen      : frozen_map;
  cs_finalizable : Z;
}.

(** External staking ledger (separate from CLST contract state). *)
Record staking_state := {
  ss_staking : Z;   (** L_t: tez backing the sTEZ tokens *)
}.

(* =========================================================================
   Well-formedness predicates
   ========================================================================= *)

Definition wf_state (s : clst_state) : Prop :=
  NoDup (map fst s.(cs_ledger)) /\
  nonneg_ledger s.(cs_ledger) /\
  NoDup (map fst s.(cs_frozen)) /\
  nonneg_ledger s.(cs_frozen) /\
  0 <= s.(cs_finalizable) /\
  ledger_sum s.(cs_ledger) = s.(cs_supply).

Definition wf_staking (ss : staking_state) : Prop :=
  0 <= ss.(ss_staking).

(* =========================================================================
   Transitions
   ========================================================================= *)

(** T1 Deposit: amount mutez → mint amount sTEZ.
    Requires: amount > 0 (enforced by the protocol; we allow 0 for generality). *)
Definition do_deposit (s : clst_state) (addr : address) (amount : Z)
    : option clst_state :=
  if amount <? 0 then None
  else
    let old_bal := ledger_get s.(cs_ledger) addr in
    Some {|
      cs_ledger      := ledger_set s.(cs_ledger) addr (old_bal + amount);
      cs_supply      := s.(cs_supply) + amount;
      cs_frozen      := s.(cs_frozen);
      cs_finalizable := s.(cs_finalizable);
    |}.

(** T3 Redeem: burn [amount] sTEZ, freeze the backing tez for [cycle].
    Requires: ledger[addr] >= amount. *)
Definition do_redeem (s : clst_state) (addr : address) (amount : Z) (cycle : Z)
    : option clst_state :=
  if amount <? 0 then None
  else
    let bal := ledger_get s.(cs_ledger) addr in
    if bal <? amount then None
    else
      let old_frozen := ledger_get s.(cs_frozen) cycle in
      Some {|
        cs_ledger      := ledger_set s.(cs_ledger) addr (bal - amount);
        cs_supply      := s.(cs_supply) - amount;
        cs_frozen      := ledger_set s.(cs_frozen) cycle (old_frozen + amount);
        cs_finalizable := s.(cs_finalizable);
      |}.

(** FA2.1 Transfer: move [amount] sTEZ from [from_] to [to_].
    Requires: ledger[from_] >= amount.
    Supply is unchanged. *)
Definition do_transfer (s : clst_state) (from_ to_ : address) (amount : Z)
    : option clst_state :=
  if amount <? 0 then None
  else
    let from_bal := ledger_get s.(cs_ledger) from_ in
    if from_bal <? amount then None
    else
      let l1  := ledger_set s.(cs_ledger) from_ (from_bal - amount) in
      let to_bal := ledger_get l1 to_ in
      Some {|
        cs_ledger      := ledger_set l1 to_ (to_bal + amount);
        cs_supply      := s.(cs_supply);
        cs_frozen      := s.(cs_frozen);
        cs_finalizable := s.(cs_finalizable);
      |}.

(** T4 Finalize: move frozen[cycle] to finalizable.
    Always succeeds (no precondition beyond state WF). *)
Definition do_finalize (s : clst_state) (cycle : Z) : clst_state :=
  let frozen_k := ledger_get s.(cs_frozen) cycle in
  {|
    cs_ledger      := s.(cs_ledger);
    cs_supply      := s.(cs_supply);
    cs_frozen      := ledger_set s.(cs_frozen) cycle 0;
    cs_finalizable := s.(cs_finalizable) + frozen_k;
  |}.

(** T2 Reward: staking ledger grows; CLST contract state unchanged.
    [do_reward] acts on the staking state only. *)
Definition do_reward (ss : staking_state) (reward : Z) : option staking_state :=
  if reward <? 0 then None
  else Some {| ss_staking := ss.(ss_staking) + reward |}.

(** T5 Slash (model only — not yet implemented in the protocol):
    staking ledger shrinks; CLST contract state unchanged. *)
Definition do_slash (ss : staking_state) (penalty : Z) : option staking_state :=
  if penalty <? 0 then None
  else if ss.(ss_staking) <? penalty then None
  else Some {| ss_staking := ss.(ss_staking) - penalty |}.

(* =========================================================================
   Initial (empty) state
   ========================================================================= *)

Definition empty_clst : clst_state :=
  {| cs_ledger := []; cs_supply := 0; cs_frozen := []; cs_finalizable := 0 |}.

Definition initial_staking (l : Z) : staking_state :=
  {| ss_staking := l |}.

Lemma wf_empty_clst : wf_state empty_clst.
Proof.
  unfold wf_state, empty_clst; simpl.
  repeat split;
    try constructor;
    try lia;
    try (intros k v Hin; simpl in Hin; contradiction).
Qed.

Lemma wf_initial_staking : forall l, 0 <= l -> wf_staking (initial_staking l).
Proof.
  intros l Hl. unfold wf_staking, initial_staking. simpl. exact Hl.
Qed.
