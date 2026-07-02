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

(* Keyed by the commitment's serialised bytes (both roots); the binary encoding
   of the two fixed-size roots is a stable, hashable key. *)
type t = (bytes, entry) Stdlib.Hashtbl.t

let create () : t = Stdlib.Hashtbl.create 16

let key commitment =
  Data_encoding.Binary.to_bytes_exn Cryptobox.Commitment.encoding commitment

let add cache entry =
  Stdlib.Hashtbl.replace
    cache
    (key entry.publication_commitment.Cryptobox.commitment)
    entry

let find cache commitment = Stdlib.Hashtbl.find_opt cache (key commitment)
