(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

(* The slot proof vectors [(u, u')] received over the [Proof_vecs] gossip topic,
   kept so the attestation-time {b proximity test} (design §3, see
   {!Attestable}) can fold a slot's held lines against them. The vectors are
   off-chain (never in storage); a received [Proof_vecs] message is admitted
   only after {!Message_validation} checks it against the on-chain
   [proof_digest], so a cached entry is the committed [(u, u')]. Keyed by the
   slot's published level and index — the coordinates a gossip [message_id]
   carries — and dropped by {!gc} once the attestation window has passed (the
   same lifecycle as {!Published_commitments}). *)
type t = (int32 * int, Cryptobox.proof_vectors) Stdlib.Hashtbl.t

let create () : t = Stdlib.Hashtbl.create 16

let add t ~level ~slot_index proof_vectors =
  Stdlib.Hashtbl.replace t (level, slot_index) proof_vectors

let find t ~level ~slot_index = Stdlib.Hashtbl.find_opt t (level, slot_index)

(* Drop every entry published strictly below [below_level] (see
   {!Published_commitments.gc}). *)
let gc t ~below_level =
  Stdlib.Hashtbl.filter_map_inplace
    (fun (level, _slot_index) pv ->
      if Int32.compare level below_level < 0 then None else Some pv)
    t
