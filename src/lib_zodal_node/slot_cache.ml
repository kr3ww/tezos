(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

type entry = {
  publication_commitment : Cryptobox.publication_commitment;
  proof_vectors : Cryptobox.proof_vectors;
  encoding : Cryptobox.encoding;
  slot_index : int;
}

(* The cached entry plus the L1 level its slot was published at, used only by
   {!gc} to age the entry out. [None] until the level is known: a producer
   encodes (and caches) a slot {e before} its [Publish_commitment] lands on L1, so
   the level is stamped later, by the daemon, when it observes the slot published
   ({!set_published_level}); a reconstructed entry ({!Rpc_server}) is added with
   its level already known. *)
type cached = {
  entry : entry;
  mutable published_level : int32 option;
  staged_at : float;
      (* Wall-clock (Unix seconds) when this slot was cached, i.e. staged for
         dissemination. For a producer this is when it encoded the slot (before
         its [Publish_commitment] lands), so the delay to its later broadcast is
         the producer dissemination hold ({!Dal_metrics.observe_dissemination_hold},
         metric #2). *)
}

(* Keyed by the commitment's serialised bytes (both roots); the binary encoding
   of the two fixed-size roots is a stable, hashable key. *)
type t = (bytes, cached) Stdlib.Hashtbl.t

let create () : t = Stdlib.Hashtbl.create 16

let key commitment =
  Data_encoding.Binary.to_bytes_exn Cryptobox.Commitment.encoding commitment

let add ?published_level cache entry =
  let k = key entry.publication_commitment.Cryptobox.commitment in
  (* Keep-first on a re-add of the same commitment (identical content yields an
     identical key, e.g. a duplicate [POST /slots]): preserve the original
     [staged_at] so the dissemination-hold clock is not restarted, and keep an
     already-stamped [published_level] rather than resetting it to [None] (which
     would leave the entry un-aged and leak the prover handle past {!gc}). *)
  let staged_at, published_level =
    match Stdlib.Hashtbl.find_opt cache k with
    | Some existing ->
        ( existing.staged_at,
          match published_level with
          | Some _ as l -> l
          | None -> existing.published_level )
    | None -> (Unix.gettimeofday (), published_level)
  in
  Stdlib.Hashtbl.replace cache k {entry; published_level; staged_at}

let find cache commitment =
  Option.map (fun c -> c.entry) (Stdlib.Hashtbl.find_opt cache (key commitment))

let staged_at cache commitment =
  Option.map
    (fun c -> c.staged_at)
    (Stdlib.Hashtbl.find_opt cache (key commitment))

let set_published_level cache commitment level =
  match Stdlib.Hashtbl.find_opt cache (key commitment) with
  | Some ({published_level = None; _} as c) -> c.published_level <- Some level
  | Some _ | None -> ()

let gc cache ~below_level =
  let pruned = ref 0 in
  Stdlib.Hashtbl.filter_map_inplace
    (fun _key c ->
      match c.published_level with
      | Some level when Int32.compare level below_level < 0 ->
          incr pruned ;
          None
      | Some _ | None -> Some c)
    cache ;
  !pruned
