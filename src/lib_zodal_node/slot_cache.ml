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
type cached = {entry : entry; mutable published_level : int32 option}

(* Keyed by the commitment's serialised bytes (both roots); the binary encoding
   of the two fixed-size roots is a stable, hashable key. *)
type t = (bytes, cached) Stdlib.Hashtbl.t

let create () : t = Stdlib.Hashtbl.create 16

let key commitment =
  Data_encoding.Binary.to_bytes_exn Cryptobox.Commitment.encoding commitment

let add ?published_level cache entry =
  Stdlib.Hashtbl.replace
    cache
    (key entry.publication_commitment.Cryptobox.commitment)
    {entry; published_level}

let find cache commitment =
  Option.map (fun c -> c.entry) (Stdlib.Hashtbl.find_opt cache (key commitment))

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
