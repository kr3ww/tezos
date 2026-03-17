(** OpCmpFunction — The abstract operation weight comparison function.

    This file defines [compare_weight : operation_weight -> operation_weight ->
    comparison], a direct transcription of [compare_operation_weight] from
    [operation_repr.ml], using the abstract types of [OpCmpTypes].

    The structure mirrors the OCaml implementation exactly:
      1. Compare [pass_of w1] vs [pass_of w2]; different passes are resolved
         by pass rank alone (lower rank = higher priority = returns Gt).
      2. Same pass: delegate to the within-pass comparison.

    Within-pass comparisons:
      - Consensus : [compare_consensus_weight]
      - Voting    : [compare_vote_weight]
      - Anonymous : [compare_anonymous_weight]
      - Manager   : [compare_manager_weight]
      - Noop      : always [Eq] (only one noop constructor)

    Return type is Rocq's [comparison] (Lt | Eq | Gt) rather than [int].
    Extraction maps this to [-1 | 0 | 1] via a [comparison_case] shim. *)

From Stdlib Require Import ZArith List Lia.
From OpCmpSpec Require Import OpCmpTypes.

Open Scope Z_scope.

(** ================================================================= *)
(** 1. Primitive comparison helpers                                    *)
(** ================================================================= *)

(** Sign-normalised comparison: returns Lt / Eq / Gt. *)

Definition cmp_nat (n1 n2 : nat) : comparison := Nat.compare n1 n2.

Definition cmp_Z (z1 z2 : Z) : comparison := Z.compare z1 z2.

(** Reverse comparison (smaller is better semantics). *)
Definition cmp_reverse (c : comparison) : comparison :=
  match c with
  | Lt => Gt
  | Eq => Eq
  | Gt => Lt
  end.

(** Lexicographic combination: compare [a1] vs [a2] first; if equal,
    compare [b] vs [b2]. *)
Definition cmp_lexico (c1 c2 : comparison) : comparison :=
  match c1 with
  | Eq => c2
  | _  => c1
  end.

(** Lexicographic comparison on [list Z] (byte lists). *)
Fixpoint cmp_list_Z (l1 l2 : list Z) : comparison :=
  match l1, l2 with
  | nil, nil       => Eq
  | nil, _         => Lt
  | _, nil         => Gt
  | h1 :: t1, h2 :: t2 =>
      cmp_lexico (cmp_Z h1 h2) (cmp_list_Z t1 t2)
  end.

(** Lexicographic comparison on [list nat] (committee / slot lists). *)
Fixpoint cmp_list_nat (l1 l2 : list nat) : comparison :=
  match l1, l2 with
  | nil, nil       => Eq
  | nil, _         => Lt
  | _, nil         => Gt
  | h1 :: t1, h2 :: t2 =>
      cmp_lexico (cmp_nat h1 h2) (cmp_list_nat t1 t2)
  end.

(** ================================================================= *)
(** 2. Round-info comparison                                           *)
(** ================================================================= *)

(** [cmp_round_infos level1 round1 level2 round2]
    Mirrors [compare_round_infos] in [operation_repr.ml].
    Lexicographic on (level, round): farther from the current state is
    greater, so the plain lexicographic order is used. *)

Definition cmp_round_infos (l1 r1 l2 r2 : Z) : comparison :=
  cmp_lexico (cmp_Z l1 l2) (cmp_Z r1 r2).

(** ================================================================= *)
(** 3. Within-consensus comparison                                     *)
(** ================================================================= *)

(** Mirrors [compare_consensus_weight].

    The six cross-kind cases:
      - attestation vs preattestation (and vice versa):
          compare (level, round); if equal, attestation wins (Gt / Lt).
      - aggregate vs attestation / preattestation (and vice versa):
          compare (level, round); if equal, aggregate wins (Gt / Lt).

    Same-kind cases:
      - preattestation vs preattestation:
          (level, round) lex, then slot reversed (smaller slot is better).
      - attestation vs attestation:
          (level, round) lex, then slot reversed, then dal_weight
          (more is better).
      - aggregate vs aggregate:
          (level, round) lex, then committee lex. *)

Definition compare_consensus_weight (w1 w2 : operation_weight) : comparison :=
  match w1, w2 with

  (* ── Preattestation vs Preattestation ─────────────────────────── *)
  | OW_preattestation l1 r1 s1, OW_preattestation l2 r2 s2 =>
      cmp_lexico
        (cmp_round_infos l1 r1 l2 r2)
        (cmp_reverse (cmp_nat s1 s2))

  (* ── Attestation vs Attestation ───────────────────────────────── *)
  | OW_attestation l1 r1 s1 d1, OW_attestation l2 r2 s2 d2 =>
      cmp_lexico
        (cmp_lexico
           (cmp_round_infos l1 r1 l2 r2)
           (cmp_reverse (cmp_nat s1 s2)))
        (cmp_nat d1 d2)

  (* ── Attestation vs Preattestation ────────────────────────────── *)
  | OW_attestation l1 r1 _ _, OW_preattestation l2 r2 _ =>
      let c := cmp_round_infos l1 r1 l2 r2 in
      match c with Eq => Gt | _ => c end

  (* ── Preattestation vs Attestation ────────────────────────────── *)
  | OW_preattestation l1 r1 _, OW_attestation l2 r2 _ _ =>
      let c := cmp_round_infos l1 r1 l2 r2 in
      match c with Eq => Lt | _ => c end

  (* ── Aggregate vs Aggregate ───────────────────────────────────── *)
  | OW_aggregate l1 r1 c1, OW_aggregate l2 r2 c2 =>
      cmp_lexico
        (cmp_round_infos l1 r1 l2 r2)
        (cmp_list_nat c1 c2)

  (* ── Aggregate vs Preattestation ─────────────────────────────── *)
  | OW_aggregate l1 r1 _, OW_preattestation l2 r2 _ =>
      let c := cmp_round_infos l1 r1 l2 r2 in
      match c with Eq => Gt | _ => c end

  (* ── Preattestation vs Aggregate ─────────────────────────────── *)
  | OW_preattestation l1 r1 _, OW_aggregate l2 r2 _ =>
      let c := cmp_round_infos l1 r1 l2 r2 in
      match c with Eq => Lt | _ => c end

  (* ── Aggregate vs Attestation ─────────────────────────────────── *)
  | OW_aggregate l1 r1 _, OW_attestation l2 r2 _ _ =>
      let c := cmp_round_infos l1 r1 l2 r2 in
      match c with Eq => Gt | _ => c end

  (* ── Attestation vs Aggregate ─────────────────────────────────── *)
  | OW_attestation l1 r1 _ _, OW_aggregate l2 r2 _ =>
      let c := cmp_round_infos l1 r1 l2 r2 in
      match c with Eq => Lt | _ => c end

  (* Unreachable: non-consensus constructors are never passed here *)
  | _, _ => Eq
  end.

(** ================================================================= *)
(** 4. Within-voting comparison                                        *)
(** ================================================================= *)

(** Mirrors [compare_vote_weight].
    Same kind: (period, source_bytes) lexicographically.
    Different kind: Proposals > Ballot. *)

Definition compare_vote_weight (w1 w2 : operation_weight) : comparison :=
  match w1, w2 with
  | OW_proposals p1 s1, OW_proposals p2 s2 =>
      cmp_lexico (cmp_Z p1 p2) (cmp_list_Z s1 s2)
  | OW_ballot p1 s1, OW_ballot p2 s2 =>
      cmp_lexico (cmp_Z p1 p2) (cmp_list_Z s1 s2)
  | OW_proposals _ _, OW_ballot _ _   => Gt
  | OW_ballot _ _,   OW_proposals _ _ => Lt
  | _, _ => Eq
  end.

(** ================================================================= *)
(** 5. Within-anonymous comparison                                     *)
(** ================================================================= *)

(** Mirrors [compare_anonymous_weight].
    Fixed type priority (higher = better):
      double_consensus > double_baking > dal_entrapment >
      vdf_revelation > seed_nonce > activate_account > drain_delegate.

    Same-kind comparisons:
      - double_consensus : (level, round) lex
      - double_baking    : (level, round) lex, then bh_hash_bytes lex
      - dal_entrapment   : (level, dal_weight) lex
      - vdf_revelation   : (result_bytes, proof_bytes) lex
      - seed_nonce       : level
      - activate_account : pkh_bytes lex
      - drain_delegate   : pkh_bytes lex *)

Definition compare_anonymous_weight (w1 w2 : operation_weight) : comparison :=
  match w1, w2 with

  (* ── Double consensus vs Double consensus ──────────────────────── *)
  | OW_double_consensus l1 r1, OW_double_consensus l2 r2 =>
      cmp_round_infos l1 r1 l2 r2

  (* ── Double consensus beats everything else ───────────────────── *)
  | OW_double_consensus _ _, _ => Gt
  | _, OW_double_consensus _ _ => Lt

  (* ── Double baking vs Double baking ───────────────────────────── *)
  | OW_double_baking l1 r1 h1, OW_double_baking l2 r2 h2 =>
      cmp_lexico (cmp_round_infos l1 r1 l2 r2) (cmp_list_Z h1 h2)

  (* ── Double baking beats the rest ─────────────────────────────── *)
  | OW_double_baking _ _ _, _ => Gt
  | _, OW_double_baking _ _ _ => Lt

  (* ── DAL entrapment vs DAL entrapment ─────────────────────────── *)
  | OW_dal_entrapment l1 d1, OW_dal_entrapment l2 d2 =>
      cmp_lexico (cmp_Z l1 l2) (cmp_nat d1 d2)

  (* ── DAL entrapment beats the rest ────────────────────────────── *)
  | OW_dal_entrapment _ _, _ => Gt
  | _, OW_dal_entrapment _ _ => Lt

  (* ── VDF revelation vs VDF revelation ────────────────────────── *)
  | OW_vdf_revelation r1 p1, OW_vdf_revelation r2 p2 =>
      cmp_lexico (cmp_list_Z r1 r2) (cmp_list_Z p1 p2)

  (* ── VDF revelation beats the rest ────────────────────────────── *)
  | OW_vdf_revelation _ _, _ => Gt
  | _, OW_vdf_revelation _ _ => Lt

  (* ── Seed nonce vs Seed nonce ─────────────────────────────────── *)
  | OW_seed_nonce l1, OW_seed_nonce l2 => cmp_Z l1 l2

  (* ── Seed nonce beats activate and drain ──────────────────────── *)
  | OW_seed_nonce _, _ => Gt
  | _, OW_seed_nonce _ => Lt

  (* ── Activate account vs Activate account ─────────────────────── *)
  | OW_activate_account p1, OW_activate_account p2 => cmp_list_Z p1 p2

  (* ── Activate account beats drain delegate ────────────────────── *)
  | OW_activate_account _, OW_drain_delegate _ => Gt
  | OW_drain_delegate _, OW_activate_account _ => Lt

  (* ── Drain delegate vs Drain delegate ─────────────────────────── *)
  | OW_drain_delegate p1, OW_drain_delegate p2 => cmp_list_Z p1 p2

  (* Unreachable *)
  | _, _ => Eq
  end.

(** ================================================================= *)
(** 6. Within-manager comparison                                       *)
(** ================================================================= *)

(** Mirrors [compare_manager_weight].

    Fee/gas ratio comparison uses cross-multiplication to avoid [Q]:
      [fee1 / gas1] ≥ [fee2 / gas2]  iff  [fee1 * gas2] ≥ [fee2 * gas1]
      (valid when [gas1, gas2 > 0]; OCaml treats [gas = 0] as [gas = 1]).

    Then compared by source key hash bytes. *)

Definition effective_gas (gas : Z) : Z :=
  if gas =? 0 then 1 else gas.

Definition compare_manager_weight (w1 w2 : operation_weight) : comparison :=
  match w1, w2 with
  | OW_manager fee1 gas1 src1, OW_manager fee2 gas2 src2 =>
      let g1 := effective_gas gas1 in
      let g2 := effective_gas gas2 in
      cmp_lexico
        (cmp_Z (fee1 * g2) (fee2 * g1))
        (cmp_list_Z src1 src2)
  | _, _ => Eq
  end.

(** ================================================================= *)
(** 7. Top-level comparison                                            *)
(** ================================================================= *)

(** [compare_weight w1 w2] mirrors [compare_operation_weight] in
    [operation_repr.ml].

    First compare [pass_of w1] vs [pass_of w2].
    Lower pass rank = higher priority, so the pass comparison is
    reversed: if [pass_of w1 < pass_of w2] then [w1 > w2] (Gt).

    Same pass: delegate to the within-pass comparison.

    Note: [compare_weight] compares weights only, not operation hashes.
    The full [Operation_repr.compare] uses the hash as a tiebreak when
    weights are equal; this model does not — it returns [Eq] on equal
    weights.  The PBT conformance test therefore compares against
    [Operation_repr.compare_operation_weight], not the hash-tiebroken
    [compare]. *)

Definition compare_weight (w1 w2 : operation_weight) : comparison :=
  let p1 := pass_of w1 in
  let p2 := pass_of w2 in
  match cmp_nat p1 p2 with
  | Lt => Gt   (* w1 is higher priority than w2 *)
  | Gt => Lt   (* w1 is lower priority than w2  *)
  | Eq =>
      (* Same pass — dispatch to within-pass comparison *)
      match w1, w2 with
      | OW_preattestation _ _ _,   _
      | OW_attestation _ _ _ _,    _
      | OW_aggregate _ _ _,        _ => compare_consensus_weight w1 w2

      | OW_proposals _ _,          _
      | OW_ballot _ _,             _ => compare_vote_weight w1 w2

      | OW_double_consensus _ _,   _
      | OW_double_baking _ _ _,    _
      | OW_dal_entrapment _ _,     _
      | OW_vdf_revelation _ _,     _
      | OW_seed_nonce _,           _
      | OW_activate_account _,     _
      | OW_drain_delegate _,       _ => compare_anonymous_weight w1 w2

      | OW_manager _ _ _,          _ => compare_manager_weight w1 w2

      | OW_noop,                   _ => Eq
      end
  end.
