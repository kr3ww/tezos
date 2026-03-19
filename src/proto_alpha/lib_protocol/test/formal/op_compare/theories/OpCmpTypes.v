(** OpCmpTypes — Abstract weight types for the operation comparison function.

    This file provides the abstract type system used to model
    [Operation_repr.compare] in proto_alpha.  The concrete OCaml types
    (Raw_level_repr.t, Round_repr.t, Signature.Public_key_hash.t, Q.t, …)
    are replaced by the minimal primitives that the comparison function
    actually inspects:

      - [Z]      for levels, rounds, and periods (signed integers)
      - [nat]    for slots, DAL weights, and pass ranks
      - [list Z] for opaque byte blobs (public key hashes, block hashes,
                  VDF results/proofs); lexicographic byte comparison matches
                  the protocol's [Public_key_hash.compare] exactly, with no
                  bookkeeping

    The manager fee/gas-limit ratio is stored as a pair [(fee, gas) : Z * Z]
    rather than as a rational number [Q.t].  Cross-multiplication is used for
    the comparison ([fee1 * gas2] vs [fee2 * gas1]), avoiding any dependency
    on [QArith] and enabling simple [lia] proofs.

    The weight is a single flat inductive with one constructor per operation
    kind (14 total), mirroring the variants of [weight] in [operation_repr.ml]
    but without the GADT structure.  This makes [compare_weight] a single
    exhaustive match in [OpCmpFunction.v]. *)

From Stdlib Require Import ZArith List.

Open Scope Z_scope.

(** ================================================================= *)
(** 1. Pass ranks                                                      *)
(** ================================================================= *)

(** The validation pass determines the top-level ordering.
    Lower pass rank = higher priority.

    Matches [compare_inner_pass] in [operation_repr.ml]:
      Consensus (0) > Voting (1) > Anonymous (2) > Manager (3) > Noop (4) *)

Definition pass_consensus  : nat := 0.
Definition pass_voting     : nat := 1.
Definition pass_anonymous  : nat := 2.
Definition pass_manager    : nat := 3.
Definition pass_noop       : nat := 4.

(** ================================================================= *)
(** 2. Abstract operation weight                                       *)
(** ================================================================= *)

(** A single flat inductive for all operation kinds.
    Field encodings:
      - levels, rounds, periods : Z  (signed; round = -1 on conversion failure)
      - slots, dal_weight, pass : nat
      - public key hashes, block hashes, VDF bytes : list Z  (raw bytes,
        each byte as a Z in [0, 255])
      - manager fee and gas : Z (both non-negative; gas = 0 treated as 1)
      - committee : list nat (list of slot indices, lexicographic)

    Constructor ordering (within a pass) follows the docstring of
    [Operation_repr.compare] in [operation_repr.mli]. *)

Inductive operation_weight : Set :=

  (** ── Consensus pass ────────────────────────────────────────────── *)

  (** [OW_preattestation level round slot]
      Mirrors [Weight_preattestation].
      Compared by (level, round) farther is better,
      then slot smaller is better. *)
  | OW_preattestation      : Z -> Z -> nat -> operation_weight

  (** [OW_attestation level round slot dal_weight]
      Mirrors [Weight_attestation].
      Compared by (level, round) farther is better, then slot smaller is
      better, then dal_weight more is better. *)
  | OW_attestation         : Z -> Z -> nat -> nat -> operation_weight

  (** [OW_aggregate level round committee]
      Mirrors [Weight_attestations_aggregate] (covers both
      Attestations_aggregate and Preattestations_aggregate).
      Compared by (level, round), then committee lexicographically. *)
  | OW_aggregate           : Z -> Z -> list nat -> operation_weight

  (** ── Voting pass ────────────────────────────────────────────────── *)

  (** [OW_proposals period source_bytes]
      Mirrors [Weight_proposals].
      Compared by (period, source_bytes) lexicographically;
      Proposals beats Ballot. *)
  | OW_proposals           : Z -> list Z -> operation_weight

  (** [OW_ballot period source_bytes]
      Mirrors [Weight_ballot]. *)
  | OW_ballot              : Z -> list Z -> operation_weight

  (** ── Anonymous pass ─────────────────────────────────────────────── *)

  (** [OW_double_consensus level round]
      Mirrors [Weight_double_consensus_operation].
      Compared by (level, round); farther is better. *)
  | OW_double_consensus    : Z -> Z -> operation_weight

  (** [OW_double_baking level round bh_hash_bytes]
      Mirrors [Weight_double_baking].
      Compared by (level, round), then block header hash bytes. *)
  | OW_double_baking       : Z -> Z -> list Z -> operation_weight

  (** [OW_dal_entrapment level dal_weight]
      Mirrors [Weight_dal_entrapment_evidence].
      Compared by (level, dal_weight). *)
  | OW_dal_entrapment      : Z -> nat -> operation_weight

  (** [OW_vdf_revelation result_bytes]
      Mirrors [Weight_vdf_revelation].
      Compared by [result_bytes] only, matching [Seed_repr.compare_vdf_solution]
      which ignores the proof component. *)
  | OW_vdf_revelation      : list Z -> operation_weight

  (** [OW_seed_nonce level]
      Mirrors [Weight_seed_nonce_revelation].
      Compared by level. *)
  | OW_seed_nonce          : Z -> operation_weight

  (** [OW_activate_account pkh_bytes]
      Mirrors [Weight_activate_account].
      Compared by Ed25519 public key hash bytes. *)
  | OW_activate_account    : list Z -> operation_weight

  (** [OW_drain_delegate delegate_bytes]
      Mirrors [Weight_drain_delegate].
      Compared by delegate key hash bytes. *)
  | OW_drain_delegate      : list Z -> operation_weight

  (** ── Manager pass ───────────────────────────────────────────────── *)

  (** [OW_manager fee gas source_bytes]
      Mirrors [Weight_manager].
      Fee/gas ratio comparison via cross-multiplication:
        [fee1 / gas1] vs [fee2 / gas2]  ≡  [fee1 * gas2] vs [fee2 * gas1]
      (valid when gas1, gas2 > 0; gas = 0 is treated as gas = 1).
      Then compared by source key hash bytes. *)
  | OW_manager             : Z -> Z -> list Z -> operation_weight

  (** ── Noop pass ──────────────────────────────────────────────────── *)

  (** [OW_noop]
      Mirrors [Weight_noop].  Failing_noop operations; lowest priority. *)
  | OW_noop                : operation_weight.

(** ================================================================= *)
(** 3. Pass rank of each constructor                                   *)
(** ================================================================= *)

(** [pass_of w] returns the pass rank of a weight.
    Lower rank = higher priority in the mempool. *)

Definition pass_of (w : operation_weight) : nat :=
  match w with
  | OW_preattestation _ _ _     => pass_consensus
  | OW_attestation _ _ _ _      => pass_consensus
  | OW_aggregate _ _ _          => pass_consensus
  | OW_proposals _ _            => pass_voting
  | OW_ballot _ _               => pass_voting
  | OW_double_consensus _ _     => pass_anonymous
  | OW_double_baking _ _ _      => pass_anonymous
  | OW_dal_entrapment _ _       => pass_anonymous
  | OW_vdf_revelation _         => pass_anonymous
  | OW_seed_nonce _             => pass_anonymous
  | OW_activate_account _       => pass_anonymous
  | OW_drain_delegate _         => pass_anonymous
  | OW_manager _ _ _            => pass_manager
  | OW_noop                     => pass_noop
  end.

(** ================================================================= *)
(** 4. Membership predicates (used in semantic theorems)               *)
(** ================================================================= *)

Definition is_consensus (w : operation_weight) : Prop :=
  pass_of w = pass_consensus.

Definition is_voting (w : operation_weight) : Prop :=
  pass_of w = pass_voting.

Definition is_anonymous (w : operation_weight) : Prop :=
  pass_of w = pass_anonymous.

Definition is_manager (w : operation_weight) : Prop :=
  pass_of w = pass_manager.

Definition is_noop (w : operation_weight) : Prop :=
  pass_of w = pass_noop.

(** ================================================================= *)
(** 5. Lemmas about pass membership (trivial by computation)           *)
(** ================================================================= *)

Lemma preattestation_is_consensus : forall l r s,
    is_consensus (OW_preattestation l r s).
Proof. reflexivity. Qed.

Lemma attestation_is_consensus : forall l r s d,
    is_consensus (OW_attestation l r s d).
Proof. reflexivity. Qed.

Lemma aggregate_is_consensus : forall l r c,
    is_consensus (OW_aggregate l r c).
Proof. reflexivity. Qed.

Lemma proposals_is_voting : forall p s,
    is_voting (OW_proposals p s).
Proof. reflexivity. Qed.

Lemma ballot_is_voting : forall p s,
    is_voting (OW_ballot p s).
Proof. reflexivity. Qed.

Lemma manager_is_manager : forall f g s,
    is_manager (OW_manager f g s).
Proof. reflexivity. Qed.
