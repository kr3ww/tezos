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

(** [attestable_dimensions store cryptobox pc pv slot_id ~row_indices
    ~col_indices] runs the ZODA {b proximity test} (design §3) over the lines
    [slot_id] is accountable for and reports, per dimension, whether the node can
    vouch for it.

    The proximity test, not mere presence: the slot-global proof-vector
    cross-check ({!Cryptobox.verify_proof_vectors}, binding [(u, u')]) must hold,
    and {e every} accountable line of a dimension must be held in [store] and
    fold correctly against the proof vectors ([Cryptobox.verify_line_proximity]).
    A line that is merely Merkle-committed (step 8) but does not fold is rejected
    here — that is what certifies [Z] is a genuine tensor codeword. [pc] carries
    the two roots and [pv] the proof vectors [(u, u')] received on the slot's
    [Proof_vecs] topic.

    [row_indices] (resp. [col_indices]) are the {e physical} line indices the
    node is accountable for on each dimension:
    - node-global (full-subscription) mode: all rows [0, m) and all columns
      [0, m');
    - per-delegate (step 9-c) mode: the delegate's [{π(t) : t ∈ T_A}] (the same
      symmetric index set on both dimensions for square data).

    A dimension with an empty index list is reported [false] (a delegate
    accountable for no line cannot vouch); callers detect "no assignment at all"
    before calling. A missing or non-folding line also yields [false] on its
    dimension.

    Traps (HLP step 11): [pkh] is the delegate the verdict is for, and
    [traps_fraction] gates the trap check — [Some f] (incentives enabled) makes
    a held, folding line that is a trap for [pkh] yield [false] on its dimension
    (an honest baker holding a trap line abstains from that dimension), while
    [None] (incentives disabled) runs no trap check. The check is per dimension,
    so a trap on a row does not prevent vouching for the columns. *)
val attestable_dimensions :
  Store.t ->
  Cryptobox.t ->
  Cryptobox.publication_commitment ->
  Cryptobox.proof_vectors ->
  Store.slot_id ->
  row_indices:int list ->
  col_indices:int list ->
  pkh:Tezos_crypto.Signature.Public_key_hash.t ->
  traps_fraction:Q.t option ->
  Tezos_zodal_node_services.Types.Attestable_event.dimension_attestation
  tzresult
  Lwt.t
