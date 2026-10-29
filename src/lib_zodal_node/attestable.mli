(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Attestability of a published ZODA slot's two dimensions, as reported by the
    node's [monitor/attestable_slots] RPC (Seam 1 of
    [dal-pq-notes/attestation-interface.md]). *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(** A set of {e physical} line indices of one dimension (rows or columns). *)
module Index_set : Set.S with type elt = int

(** [collect_verified store cryptobox pc pv slot_id ~kind ~candidates ~verified]
    returns [verified] augmented with the [candidates] indices of dimension
    [kind] that are held in [store] and pass the proximity fold
    ({!Cryptobox.verify_line_proximity}, design §3), skipping any already in
    [verified]. By persisting [verified] across arrivals the caller folds each
    line at most once — the costly primitive — so accumulating a slot's verdict
    over its incremental line arrivals is linear, not quadratic, in the line
    count (option (a)). {!Cryptobox.verify_proof_vectors} must hold first: a
    line's proximity proof is only meaningful against valid [(u, u')]. *)
val collect_verified :
  Store.t ->
  Cryptobox.t ->
  Cryptobox.publication_commitment ->
  Cryptobox.proof_vectors ->
  Store.slot_id ->
  kind:Cryptobox.line_kind ->
  candidates:int list ->
  verified:Index_set.t ->
  Index_set.t tzresult Lwt.t

(** [dimension_vouched ~verified ~indices] is [true] iff [indices] is non-empty
    and every one is in [verified] (from {!collect_verified}) — i.e. the node
    holds and has folded every line it is accountable for on that dimension. A
    pure subset test (no crypto), cheap to re-run per delegate; an empty
    [indices] is [false] (a delegate accountable for no line cannot vouch). *)
val dimension_vouched : verified:Index_set.t -> indices:int list -> bool

(** [verify_arrived cryptobox pc pv ~candidates ~verified line] folds a single
    just-arrived [line] in hand — no [Store] read — adding its physical index to
    [verified] iff [line] is one of the [candidates] (a physical line some served
    delegate is accountable for) and passes
    {!Cryptobox.verify_line_proximity}. Already-verified or non-candidate lines
    are returned unchanged, skipping the fold. This is the per-arrival path: it
    keeps a slot's verdict accumulating in {e O(1)} per gossip line instead of
    re-scanning the whole candidate set against the store on every arrival;
    {!collect_verified} remains for the one-shot catch-up of lines that arrived
    before the slot's proof vectors did. As for {!collect_verified},
    {!Cryptobox.verify_proof_vectors} must hold first. *)
val verify_arrived :
  Cryptobox.t ->
  Cryptobox.publication_commitment ->
  Cryptobox.proof_vectors ->
  candidates:Index_set.t ->
  verified:Index_set.t ->
  Cryptobox.line ->
  Index_set.t

(** [dimension_has_trap store slot_id ~commitment ~kind ~indices ~pkh
    ~traps_fraction] is [true] iff some line of [indices] on dimension [kind],
    held in [store], is a trap for [pkh] (HLP step 11), the slot being
    committed by [commitment]. An honest baker holding a trap line must
    abstain from that dimension, so a caller downgrades an otherwise-vouched
    dimension (see {!dimension_vouched}) to [false] when this holds. Only the
    cheap trap hash runs — never the proximity fold — so it does not disturb
    {!collect_verified}'s fold accounting; a line absent from [store] is treated
    as "no trap here" (a caller consults it only once [dimension_vouched] already
    holds, i.e. every accountable line is held and folded). A line whose trap
    preimage cannot be built is assumed to be a trap (fail closed). Emits
    {!Event.trap_check} once per call, so the (un-memoized) per-arrival re-scan
    rate is observable. *)
val dimension_has_trap :
  Store.t ->
  Store.slot_id ->
  commitment:Cryptobox.commitment ->
  kind:Cryptobox.line_kind ->
  indices:int list ->
  pkh:Tezos_crypto.Signature.Public_key_hash.t ->
  traps_fraction:Q.t ->
  bool tzresult Lwt.t

(**/**)

module Internal_for_tests : sig
  (** [attestable_dimensions store cryptobox pc pv slot_id ~row_indices
      ~col_indices] runs the ZODA {b proximity test} (design §3) over the lines
      [slot_id] is accountable for and reports, per dimension, whether the node
      can vouch for it.

      Test-only: a self-contained {e one-shot} variant against a fresh, empty
      verified set, kept as the regression anchor for {!collect_verified} and
      {!dimension_vouched} composed together. The daemon does not use it — it
      accumulates the verified set across a slot's arrivals (option (a)) so each
      line folds at most once, rather than re-folding the whole set per call.

      The proximity test, not mere presence: the slot-global proof-vector
      cross-check ({!Cryptobox.verify_proof_vectors}, binding [(u, u')]) must
      hold, and {e every} accountable line of a dimension must be held in [store]
      and fold correctly against the proof vectors
      ([Cryptobox.verify_line_proximity]). A line that is merely Merkle-committed
      (step 8) but does not fold is rejected here — that is what certifies [Z] is
      a genuine tensor codeword. [pc] carries the two roots and [pv] the proof
      vectors [(u, u')] received on the slot's [Proof_vecs] topic.

      [row_indices] (resp. [col_indices]) are the {e physical} line indices the
      node is accountable for on each dimension:
      - node-global (full-subscription) mode: all rows [0, m) and all columns
        [0, m');
      - per-delegate (step 9-c) mode: the delegate's [{π(t) : t ∈ T_A}] (the same
        symmetric index set on both dimensions for square data).

      A dimension with an empty index list is reported [false] (a delegate
      accountable for no line cannot vouch); callers detect "no assignment at
      all" before calling. A missing or non-folding line also yields [false] on
      its dimension. *)
  val attestable_dimensions :
    Store.t ->
    Cryptobox.t ->
    Cryptobox.publication_commitment ->
    Cryptobox.proof_vectors ->
    Store.slot_id ->
    row_indices:int list ->
    col_indices:int list ->
    Tezos_zodal_node_services.Types.Attestable_event.dimension_attestation
    tzresult
    Lwt.t
end
