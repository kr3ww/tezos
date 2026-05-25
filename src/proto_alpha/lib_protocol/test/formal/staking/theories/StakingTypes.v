(** StakingTypes — Abstract types for the staking pseudotoken subsystem.

    Types are concrete enough for extraction and computable invariant checks,
    but abstract enough to remain independent of protocol-specific encodings.
    Addresses are represented as [list Z] (canonical byte lists), matching the
    convention used in the validation and op_compare formal specs. *)

From Stdlib Require Import ZArith List Bool.
Import ListNotations.

(* =========================================================================
   Base scalar types
   ========================================================================= *)

(** An address is a canonical byte sequence.  [list Z] is the same
    representation used across the Tezos formal spec projects. *)
Definition address := list Z.

(** Decidable equality on addresses. *)
Definition address_eqb (a b : address) : bool :=
  match list_eq_dec Z.eq_dec a b with
  | left _  => true
  | right _ => false
  end.

Lemma address_eqb_refl : forall a, address_eqb a a = true.
Proof.
  intros a. unfold address_eqb.
  destruct (list_eq_dec Z.eq_dec a a) as [_ | Hne].
  - reflexivity.
  - exfalso. apply Hne. reflexivity.
Qed.

Lemma address_eqb_eq : forall a b, address_eqb a b = true <-> a = b.
Proof.
  intros a b. unfold address_eqb.
  destruct (list_eq_dec Z.eq_dec a b) as [Heq | Hne].
  - split; intros; [exact Heq | reflexivity].
  - split; intros H; [discriminate H | exfalso; apply Hne; exact H].
Qed.

Lemma address_eqb_neq : forall a b, address_eqb a b = false <-> a <> b.
Proof.
  intros a b. unfold address_eqb.
  destruct (list_eq_dec Z.eq_dec a b) as [Heq | Hne].
  - split; intros H; [discriminate H | exfalso; apply H; exact Heq].
  - split; intros; [exact Hne | reflexivity].
Qed.

(* =========================================================================
   Staker map — finite map as association list
   ========================================================================= *)

(** A staker map is an association list from address to pseudotoken balance.
    Keys are not required to be unique for the definitions, but invariant
    proofs assume unique keys (the protocol enforces this). *)
Definition staker_map := list (address * Z).

(** Look up the pseudotoken balance for [a].  Returns [Z.zero] if not found. *)
Fixpoint staker_lookup (a : address) (m : staker_map) : Z :=
  match m with
  | []             => Z.zero
  | (k, v) :: rest =>
    if address_eqb a k then v else staker_lookup a rest
  end.

(** Update the pseudotoken balance for [a] to [v].
    If [a] is already present, replaces its entry; otherwise appends. *)
Fixpoint staker_update (a : address) (v : Z) (m : staker_map) : staker_map :=
  match m with
  | []             => [(a, v)]
  | (k, w) :: rest =>
    if address_eqb a k then (k, v) :: rest
    else (k, w) :: staker_update a v rest
  end.

(** Sum of all pseudotoken balances in the map. *)
Fixpoint staker_sum (m : staker_map) : Z :=
  match m with
  | []             => Z.zero
  | (_, v) :: rest => Z.add v (staker_sum rest)
  end.

(* =========================================================================
   Address list — finite set via list + decidable membership
   ========================================================================= *)

(** [list_contains a l] is [true] iff some element of [l] equals [a]. *)
Fixpoint list_contains (a : address) (l : list address) : bool :=
  match l with
  | []       => false
  | x :: rest => if address_eqb a x then true else list_contains a rest
  end.

(** Idempotent add: inserts [a] at the head only if not already present. *)
Definition list_add (a : address) (l : list address) : list address :=
  if list_contains a l then l else a :: l.

(** Remove every occurrence of [a] from [l]. *)
Fixpoint list_remove (a : address) (l : list address) : list address :=
  match l with
  | []       => []
  | x :: rest =>
      if address_eqb a x then list_remove a rest
      else x :: list_remove a rest
  end.

Lemma list_contains_add_same : forall a l,
  list_contains a (list_add a l) = true.
Proof.
  intros a l. unfold list_add.
  destruct (list_contains a l) eqn:E. exact E.
  simpl. rewrite address_eqb_refl. reflexivity.
Qed.

Lemma list_contains_remove_same : forall a l,
  list_contains a (list_remove a l) = false.
Proof.
  intros a l. induction l as [| x rest IH].
  - reflexivity.
  - simpl. destruct (address_eqb a x) eqn:E. exact IH.
    simpl. rewrite E. exact IH.
Qed.

(* =========================================================================
   Pseudotoken state
   ========================================================================= *)

(** The slice of staking state relevant to pseudotoken conservation.

    - [total_pseudotokens]: total pseudotokens in circulation (= denominator
      in the protocol's staking pseudotokens storage).
    - [staked_frozen]: the delegate's total staked-frozen tez (in mutez).
    - [stakers]: per-staker pseudotoken balances (numerators). *)
Record pt_state := {
  total_pseudotokens : Z;
  staked_frozen      : Z;
  stakers            : staker_map;
}.

(** Empty initial state: no stakers, no tez staked. *)
Definition empty_pt_state : pt_state := {|
  total_pseudotokens := Z.zero;
  staked_frozen      := Z.zero;
  stakers            := [];
|}.
