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

(** [attestable_dimensions store cryptobox slot_id] is what the node can
    currently vouch for on each dimension of [slot_id].

    {b Presence stub (step 8 deferred).} A dimension counts as cleared once the
    store holds {e all} of its lines — [row] iff [count Row = number_of_rows],
    [col] iff [count Col = number_of_columns] — taking a held line as a verified
    line. The real proximity test (Merkle path to the dimension root +
    proof-vector consistency, design §3 steps 2–3) is wired at step 8.

    {b Node-global stub (step 9-c deferred).} The count is over every line the
    node holds, i.e. the node's node-global hold; it is {e not} restricted to a
    delegate's assigned lines [S_pkh]. The per-delegate assignment lands with the
    committee-driven subscription of step 9-c. *)
val attestable_dimensions :
  Store.t ->
  Cryptobox.t ->
  Store.slot_id ->
  Tezos_zodal_node_services.Types.Attestable_event.dimension_attestation
  tzresult
  Lwt.t

(** [attestable_dimensions_for_topics store slot_id ~topics] is what the node can
    vouch for on [slot_id] {e restricted to} the assigned line-topic indices
    [topics] (a delegate's [T_A], HLP step 9-c): [row] iff the store holds a
    [Line] of kind [Row] at every [index] in [topics], [col] likewise for [Col]
    (so the topic index is read as the line index — exact at the [B = 1]
    default, see [dal-pq-notes/step-9b-line-assignment.md]). Same step-8 presence
    stub as {!attestable_dimensions}. With [topics = []] both dimensions are
    vacuously cleared, so callers handle the "no assignment" case separately. *)
val attestable_dimensions_for_topics :
  Store.t ->
  Store.slot_id ->
  topics:int list ->
  Tezos_zodal_node_services.Types.Attestable_event.dimension_attestation
  tzresult
  Lwt.t
