(** ValidationTypes — Abstract types and records mirroring the validation-
    relevant slice of the Tezos alpha protocol.

    Types are concrete enough to support computable definitions and extraction,
    but abstract enough to remain independent of protocol-specific encodings.
    Addresses and hashes are represented as [list Z] (canonical byte lists). *)

From Stdlib Require Import ZArith List Bool.
Import ListNotations.

(* =========================================================================
   Base scalar types
   ========================================================================= *)

(** An address is a canonical byte sequence (public key hash serialised to
    bytes).  [list Z] is the same representation used in [op_compare]. *)
Definition address := list Z.

(** An operation hash is a 32-byte Blake2b digest represented as [list Z]. *)
Definition op_hash := list Z.

(** Equality on addresses — decidable via [list Z] equality. *)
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
  - split.
    + intros _. exact Heq.
    + intros _. reflexivity.
  - split.
    + intros Habs. discriminate Habs.
    + intros Heq. exfalso. apply Hne. exact Heq.
Qed.

Lemma address_eqb_neq : forall a b, address_eqb a b = false <-> a <> b.
Proof.
  intros a b. unfold address_eqb.
  destruct (list_eq_dec Z.eq_dec a b) as [Heq | Hne].
  - split.
    + intros Habs. discriminate Habs.
    + intros Hne. exfalso. apply Hne. exact Heq.
  - split.
    + intros _. exact Hne.
    + intros _. reflexivity.
Qed.

(* =========================================================================
   Validation pass
   ========================================================================= *)

(** The five validation passes, ordered by priority (lower = higher priority).
    Mirrors [operation_repr.ml]'s pass GADT. *)
Inductive pass :=
  | P_Consensus   (** pass 0: preattestation, attestation, aggregate *)
  | P_Voting      (** pass 1: proposals, ballot *)
  | P_Anonymous   (** pass 2: denunciations, seed nonce, VDF, activation, drain *)
  | P_Manager     (** pass 3: manager operations (transfers, calls, …) *)
  | P_Noop.       (** pass 4: failing_noop *)

Definition pass_rank (p : pass) : nat :=
  match p with
  | P_Consensus => 0
  | P_Voting    => 1
  | P_Anonymous => 2
  | P_Manager   => 3
  | P_Noop      => 4
  end.

Definition pass_le (p1 p2 : pass) : bool :=
  Nat.leb (pass_rank p1) (pass_rank p2).

(* =========================================================================
   Operation
   ========================================================================= *)

(** The fields each operation kind exposes to the validator.
    Only the fields that validation actually inspects are included.

    - [Op_manager src counter fee gas_limit]: a manager operation batch
      from [src] with the given [counter], [fee] (in mutez), and [gas_limit].
      Validity = solvability: counter matches, fee ≤ balance, gas in bounds.

    - [Op_consensus slot level round]: a consensus operation
      (preattestation / attestation / aggregate).
      Conflict key: [(slot, level, round)].

    - [Op_voting src]: a voting operation (proposals or ballot).
      Conflict key: [src].

    - [Op_anonymous h]: an anonymous operation (denunciation, seed nonce, …).
      Conflict key: operation hash [h].

    - [Op_noop]: a failing_noop; always valid, never conflicts. *)
Inductive operation :=
  | Op_manager   : address -> Z -> Z -> Z -> operation
    (** source, expected_counter, fee, gas_limit *)
  | Op_consensus : nat -> Z -> Z -> operation
    (** slot, level, round *)
  | Op_voting    : address -> operation
    (** source (delegate) *)
  | Op_anonymous : op_hash -> operation
    (** unique hash *)
  | Op_noop      : operation.

Definition pass_of (op : operation) : pass :=
  match op with
  | Op_manager   _ _ _ _ => P_Manager
  | Op_consensus _ _ _   => P_Consensus
  | Op_voting    _       => P_Voting
  | Op_anonymous _       => P_Anonymous
  | Op_noop              => P_Noop
  end.

(* =========================================================================
   Context
   ========================================================================= *)

(** The slice of protocol context that validation reads.

    - [balance src]: spendable balance of [src] in mutez.
    - [counter src]: the next expected counter for [src].
    - [block_gas_remaining]: remaining gas budget for the block. *)
Record context := {
  balance             : address -> Z;
  counter             : address -> Z;
  block_gas_remaining : Z;
}.

(* =========================================================================
   Conflict state
   ========================================================================= *)

(** Tracks which operation keys have already been validated in the current
    block.  Each field corresponds to one pass's conflict map.

    The 1M (one-operation-per-manager-per-block) restriction is encoded by
    [manager_seen]: a source address maps to [true] once any of its operations
    has been validated.

    Consensus, voting, and anonymous maps use their natural conflict keys. *)
Record conflict_state := {
  manager_seen   : address -> bool;
    (** 1M: [true] if this source has been validated *)
  consensus_seen : nat -> Z -> Z -> bool;
    (** [true] if this (slot, level, round) triple has been validated *)
  voting_seen    : address -> bool;
    (** [true] if this delegate has voted in the current period *)
  anonymous_seen : op_hash -> bool;
    (** [true] if this operation hash has been validated *)
}.

Definition empty_conflict_state : conflict_state := {|
  manager_seen   := fun _     => false;
  consensus_seen := fun _ _ _ => false;
  voting_seen    := fun _     => false;
  anonymous_seen := fun _     => false;
|}.
