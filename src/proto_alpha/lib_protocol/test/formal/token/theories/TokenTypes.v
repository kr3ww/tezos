(** TokenTypes — Abstract model of the Tezos Token module.

    Three-account architecture from token.mli (Nomadic Labs, 2022):
    - infinite_source → container  (mint,  total_supply ++)
    - container       → infinite_sink (burn,  total_supply --)
    - container       → container  (move,  total_supply preserved)

    Conservation invariant: ledger_sum(balances) = total_supply
*)

From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   Account kinds
   ========================================================================= *)

Definition address := Z.

Inductive giver_kind : Type :=
  | GiverSource
  | GiverContainer (c : address).

Inductive receiver_kind : Type :=
  | ReceiverSink
  | ReceiverContainer (c : address).

(* =========================================================================
   Ledger
   ========================================================================= *)

Definition ledger := list (address * Z).

Fixpoint ledger_get (l : ledger) (a : address) : Z :=
  match l with
  | []           => 0
  | (k, v) :: t  => if Z.eqb k a then v else ledger_get t a
  end.

Definition ledger_set (l : ledger) (a : address) (v : Z) : ledger :=
  (a, v) :: filter (fun p => negb (Z.eqb (fst p) a)) l.

Lemma ledger_get_set_same : forall l a v,
    ledger_get (ledger_set l a v) a = v.
Proof.
  intros l a v.
  unfold ledger_set. simpl. rewrite Z.eqb_refl. reflexivity.
Qed.

Lemma ledger_get_set_other : forall l a b v,
    a <> b ->
    ledger_get (ledger_set l a v) b = ledger_get l b.
Proof.
  intros l a b v Hab.
  assert (Hne : Z.eqb a b = false).
  { apply Z.eqb_neq. exact Hab. }
  unfold ledger_set. simpl. rewrite Hne.
  induction l as [| [k w] t IH].
  - reflexivity.
  - simpl.
    destruct (Z.eqb k a) eqn:Hka.
    + apply Z.eqb_eq in Hka. subst. simpl. rewrite Hne. exact IH.
    + simpl. destruct (Z.eqb k b) eqn:Hkb.
      * reflexivity.
      * exact IH.
Qed.

(* =========================================================================
   Ledger sum and conservation lemmas
   ========================================================================= *)

Definition ledger_sum (l : ledger) : Z :=
  fold_right (fun p acc => snd p + acc) 0 l.

(** filter removes all entries with key a; their sum = ledger_get l a when NoDup. *)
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
    simpl.
    destruct (Z.eqb k a) eqn:Hka.
    + (* k = a: filter drops this entry *)
      apply Z.eqb_eq in Hka. subst.
      simpl.
      rewrite (IH Hnd').
      assert (H0 : ledger_get t a = 0)
        by (apply ledger_get_notin_zero; exact Hni).
      rewrite H0. ring.
    + (* k <> a: filter keeps this entry *)
      simpl.
      rewrite (IH Hnd'). ring.
Qed.

Lemma ledger_sum_set_update : forall l a v_old v_new,
    ledger_get l a = v_old ->
    NoDup (map fst l) ->
    ledger_sum (ledger_set l a v_new) = ledger_sum l - v_old + v_new.
Proof.
  intros l a v_old v_new Hget Hnd.
  unfold ledger_set. simpl.
  rewrite <- Hget.
  rewrite ledger_sum_filter_remove; [ring | exact Hnd].
Qed.

(* =========================================================================
   NoDup after ledger_set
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

(** Setting the same key twice collapses to a single set. *)
Lemma ledger_set_twice : forall l a v1 v2,
    ledger_set (ledger_set l a v1) a v2 = ledger_set l a v2.
Proof.
  intros l a v1 v2.
  unfold ledger_set. simpl. rewrite Z.eqb_refl. simpl.
  f_equal.
  induction l as [| [k w] t IH].
  - reflexivity.
  - simpl.
    destruct (Z.eqb k a) eqn:Hka.
    + simpl. exact IH.
    + simpl. rewrite Hka. simpl. f_equal. exact IH.
Qed.

(* =========================================================================
   Non-negativity after ledger_set
   ========================================================================= *)

Lemma nonneg_ledger_set : forall l a v_new,
    (forall k w, In (k, w) l -> 0 <= w) ->
    0 <= v_new ->
    forall k w, In (k, w) (ledger_set l a v_new) -> 0 <= w.
Proof.
  intros l a v_new Hnn Hv k w Hin.
  unfold ledger_set in Hin. simpl in Hin.
  destruct Hin as [Heq | Hin'].
  - injection Heq as H1 H2. subst. exact Hv.
  - apply filter_In in Hin'. exact (Hnn k w (proj1 Hin')).
Qed.

(** Sum of a non-negative ledger is non-negative. *)
Lemma ledger_sum_nonneg : forall l,
    (forall k w, In (k, w) l -> 0 <= w) ->
    0 <= ledger_sum l.
Proof.
  intros l Hnn.
  induction l as [| [k w] t IH].
  - simpl. lia.
  - simpl.
    assert (Hw : 0 <= w) by (apply (Hnn k w); simpl; left; reflexivity).
    assert (Ht : 0 <= ledger_sum t).
    { apply IH. intros a v Hin. apply (Hnn a v). simpl. right. exact Hin. }
    lia.
Qed.

(** A single balance is at most the total sum (all entries non-negative, NoDup). *)
Lemma ledger_get_le_sum : forall l a,
    NoDup (map fst l) ->
    (forall k w, In (k, w) l -> 0 <= w) ->
    ledger_get l a <= ledger_sum l.
Proof.
  intros l a Hnd Hnn.
  assert (Hfilter : 0 <= ledger_sum (filter (fun p => negb (Z.eqb (fst p) a)) l)).
  { apply ledger_sum_nonneg.
    intros k w Hin. apply filter_In in Hin. exact (Hnn k w (proj1 Hin)). }
  rewrite ledger_sum_filter_remove in Hfilter; [| exact Hnd].
  lia.
Qed.

(** Non-negativity of ledger_get follows from the per-entry invariant. *)
Lemma ledger_get_nonneg : forall l c,
    (forall k w, In (k, w) l -> 0 <= w) ->
    0 <= ledger_get l c.
Proof.
  intros l c Hnn.
  induction l as [| [hk hv] t IH].
  - simpl. lia.
  - simpl. destruct (Z.eqb hk c) eqn:Hkc.
    + apply Z.eqb_eq in Hkc. subst.
      apply (Hnn c hv). simpl. left. reflexivity.
    + apply IH. intros a v Hin. apply (Hnn a v). simpl. right. exact Hin.
Qed.

(* =========================================================================
   Error type and result monad
   ========================================================================= *)

Inductive token_error : Type :=
  | InsufficientBalance (a : address) (bal : Z) (amount : Z)
  | NegativeAmount.

Definition tres (A : Type) := sum token_error A.

Definition tok_ok  {A} (x : A)           : tres A := inr x.
Definition tok_err {A} (e : token_error) : tres A := inl e.

Definition tok_bind {A B} (x : tres A) (f : A -> tres B) : tres B :=
  match x with inl e => inl e | inr v => f v end.

Notation "x >>= f" := (tok_bind x f) (at level 50, left associativity).

(* =========================================================================
   Protocol state
   ========================================================================= *)

Record token_state := {
  balances     : ledger;
  total_supply : Z;
}.

Definition empty_state : token_state :=
  {| balances := []; total_supply := 0 |}.

(* =========================================================================
   Operations
   ========================================================================= *)

Definition do_mint (st : token_state) (c : address) (amount : Z)
    : tres token_state :=
  if amount <? 0 then tok_err NegativeAmount
  else tok_ok {|
    balances     := ledger_set st.(balances) c
                      (ledger_get st.(balances) c + amount);
    total_supply := st.(total_supply) + amount;
  |}.

Definition do_burn (st : token_state) (c : address) (amount : Z)
    : tres token_state :=
  if amount <? 0 then tok_err NegativeAmount
  else
    let bal := ledger_get st.(balances) c in
    if bal <? amount
    then tok_err (InsufficientBalance c bal amount)
    else tok_ok {|
      balances     := ledger_set st.(balances) c (bal - amount);
      total_supply := st.(total_supply) - amount;
    |}.

Definition do_move (st : token_state) (src dst : address) (amount : Z)
    : tres token_state :=
  if amount <? 0 then tok_err NegativeAmount
  else
    let src_bal := ledger_get st.(balances) src in
    if src_bal <? amount
    then tok_err (InsufficientBalance src src_bal amount)
    else
      let l1   := ledger_set st.(balances) src (src_bal - amount) in
      let dst1 := ledger_get l1 dst in
      tok_ok {|
        balances     := ledger_set l1 dst (dst1 + amount);
        total_supply := st.(total_supply);
      |}.

Definition transfer (st : token_state) (g : giver_kind) (r : receiver_kind)
    (amount : Z) : tres token_state :=
  match g, r with
  | GiverSource,       ReceiverContainer c => do_mint st c amount
  | GiverContainer c,  ReceiverSink        => do_burn st c amount
  | GiverContainer s,  ReceiverContainer d => do_move st s d amount
  | GiverSource,       ReceiverSink        =>
      if amount <? 0 then tok_err NegativeAmount else tok_ok st
  end.

(* =========================================================================
   Invariants
   ========================================================================= *)

Definition well_formed (st : token_state) : Prop :=
  (forall a v, In (a, v) st.(balances) -> 0 <= v) /\
  NoDup (map fst st.(balances)) /\
  0 <= st.(total_supply).

Definition conservation (st : token_state) : Prop :=
  ledger_sum st.(balances) = st.(total_supply).

(* =========================================================================
   do_spend / do_credit helpers (for do_transfer_n)
   ========================================================================= *)

(** [do_spend st c amount]: debit [amount] from container [c].
    Updates balances only; [total_supply] is unchanged. *)
Definition do_spend (st : token_state) (c : address) (amount : Z)
    : tres token_state :=
  if amount <? 0 then tok_err NegativeAmount
  else
    let bal := ledger_get st.(balances) c in
    if bal <? amount
    then tok_err (InsufficientBalance c bal amount)
    else tok_ok {|
      balances     := ledger_set st.(balances) c (bal - amount);
      total_supply := st.(total_supply);
    |}.

(** [do_credit st c amount]: credit [amount] to container [c].
    Updates balances only; [total_supply] is unchanged. *)
Definition do_credit (st : token_state) (c : address) (amount : Z)
    : tres token_state :=
  if amount <? 0 then tok_err NegativeAmount
  else tok_ok {|
    balances     := ledger_set st.(balances) c
                      (ledger_get st.(balances) c + amount);
    total_supply := st.(total_supply);
  |}.

(** [spend_fold st givers]: fold [do_spend] over an [(address * amount)] list.
    Returns the updated state and the total amount debited. *)
Fixpoint spend_fold (st : token_state) (givers : list (address * Z))
    : tres (token_state * Z) :=
  match givers with
  | [] => tok_ok (st, 0)
  | (c, amt) :: rest =>
      do_spend st c amt >>= fun st1 =>
      spend_fold st1 rest >>= fun '(st2, total) =>
      tok_ok (st2, amt + total)
  end.

(** [do_transfer_n st givers receiver]: multi-giver transfer.

    Semantics mirror [token.ml]'s [transfer_n]:
    1. Filter zero-amount givers.
    2. If the filtered list is empty, return [st] unchanged.
    3. Fold [do_spend] over the filtered givers, accumulating the total debited.
    4. [do_credit] the accumulated total to [receiver]. *)
Definition do_transfer_n (st : token_state)
    (givers : list (address * Z)) (receiver : address)
    : tres token_state :=
  let givers' := filter (fun p => negb (Z.eqb (snd p) 0)) givers in
  match givers' with
  | [] => tok_ok st
  | _ =>
      spend_fold st givers' >>= fun '(st1, total) =>
      do_credit st1 receiver total
  end.
