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

(** [add ?published_level cache entry] caches [entry] under its commitment
    ([entry.publication_commitment.commitment]). [published_level] is the L1 level
    the slot was published at, used by {!gc} to age the entry out; omit it when the
    level is not yet known (a producer caches the slot before its
    [Publish_commitment] lands — the level is then stamped by
    {!set_published_level}), pass it when it is (a reconstructed entry, see
    {!Rpc_server}). *)
val add : ?published_level:int32 -> t -> entry -> unit

(** [find cache commitment] is the cached entry whose row-root is [commitment],
    if any. The page-serving RPC ({!Rpc_server.get_slot_pages_handler}), which is
    keyed by [(published_level, slot_index)], resolves those coordinates to a
    commitment through {!Published_commitments} (the node's authoritative
    [(level, index) -> publication bundle] map) and then looks the entry up here — so the
    level is honoured and the serve is unambiguous even when the producer holds
    several slots at the same index across the attestation window. *)
val find : t -> Cryptobox.commitment -> entry option

(** [staged_at cache commitment] is the wall-clock (Unix seconds) at which the
    entry under [commitment] was cached (staged for dissemination), if any. For a
    producer's own slot this is when it was encoded — before the on-chain
    publication — so the delay from it to the slot's later broadcast is the
    producer dissemination hold (metric #2). *)
val staged_at : t -> Cryptobox.commitment -> float option

(** [set_published_level cache commitment level] stamps the entry cached under
    [commitment] with the L1 [level] its slot was published at, so {!gc} can age it
    out. A no-op if no entry is cached under [commitment] or one is already
    stamped: an entry is published at exactly one level, and the daemon calls this
    once, when it first observes the slot on L1. *)
val set_published_level : t -> Cryptobox.commitment -> int32 -> unit

(** [gc cache ~below_level] drops every cached entry whose slot was published at a
    level strictly below [below_level], returning how many were dropped. Entries
    not yet stamped with a published level ({!set_published_level}) are kept — a
    just-encoded, not-yet-published slot must not be evicted before it is even
    disseminated. Called each finalized head at the {e hot-cache} floor
    ({!Window.slot_cache_retention}, the short dissemination window): past it, the
    node no longer holds the (large) prover handle in memory and serves the slot by
    re-encoding from the compact on-disk {!Slot_payload_store}
    ({!Rpc_server.resolve_entry}). *)
val gc : t -> below_level:int32 -> int
