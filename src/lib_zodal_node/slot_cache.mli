(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** In-memory cache of locally produced ZODA slots, keyed by their durable
    commitment (the row-root).

    A producer encodes a slot before its [Publish_commitment] operation is
    injected on L1; the encoding handle, publication bundle and proof vectors
    are kept here until the node sees the slot published on-chain (the
    L1-triggered dissemination of step 6c), at which point it broadcasts the
    cached proof vectors (step 6c) and, later, the lines (step 7). *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

type entry = {
  publication_commitment : Cryptobox.publication_commitment;
  proof_vectors : Cryptobox.proof_vectors;
  encoding : Cryptobox.encoding;
      (** The full encoded square, kept for line extraction in step 7. *)
  slot_index : int;
}

type t

val create : unit -> t

(** [add cache entry] caches [entry] under its commitment
    ([entry.publication_commitment.commitment]). *)
val add : t -> entry -> unit

(** [find cache commitment] is the cached entry whose row-root is [commitment],
    if any. The page-serving RPC ({!Rpc_server.get_slot_pages_handler}), which is
    keyed by [(published_level, slot_index)], resolves those coordinates to a
    commitment through {!Published_commitments} (the node's authoritative
    [(level, index) -> bundle] map) and then looks the entry up here — so the
    level is honoured and the serve is unambiguous even when the producer holds
    several slots at the same index across the attestation window. *)
val find : t -> Cryptobox.commitment -> entry option
