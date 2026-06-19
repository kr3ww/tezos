(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Reads the ZODA DAL slot headers published on Layer 1.

    To stay decoupled from the protocol libraries, the node does {b not} link
    [proto_alpha]; instead it reconstructs the protocol RPC
    [GET /chains/main/blocks/<block>/context/dal/published_slot_headers] and a
    binary-compatible decoder for its output. The header wire format mirrors
    [Zodal_slot_repr.Header.encoding] exactly; the e2e tezt guards against
    drift. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

type published_header = {
  published_level : int32;
  slot_index : int;
  commitment : Cryptobox.commitment;
}

(* Binary-compatible replica of proto_alpha's [Dal.Slot.Header.encoding]:
   [union [Tag 0 -> merge_objs (version "0") (merge_objs (level,index) commitment)]].
   The commitment is the ZODA row-root, so we reuse the cryptobox encoding. *)
let published_header_encoding =
  let open Data_encoding in
  union
    [
      case
        ~title:"v0"
        (Tag 0)
        (merge_objs
           (obj1 (req "version" (constant "0")))
           (merge_objs
              (obj2 (req "level" int32) (req "index" uint8))
              (obj1 (req "commitment" Cryptobox.Commitment.encoding))))
        (fun {published_level; slot_index; commitment} ->
          Some ((), ((published_level, slot_index), commitment)))
        (fun ((), ((published_level, slot_index), commitment)) ->
          {published_level; slot_index; commitment});
    ]

let level_query =
  let open Tezos_rpc.Query in
  query (fun level -> level)
  |+ opt_field "level" Tezos_rpc.Arg.int32 (fun l -> l)
  |> seal

let published_slot_headers_service =
  Tezos_rpc.Service.get_service
    ~description:"ZODA DAL slot headers published at a given level."
    ~query:level_query
    ~output:(Data_encoding.list published_header_encoding)
    Tezos_rpc.Path.(
      open_root / "chains" / "main" / "blocks" /: Tezos_rpc.Arg.string
      / "context" / "dal" / "published_slot_headers")

(** [get_published_slot_headers cctxt ~level] returns the slot headers published
    at [level], read from the context of the block at that level. *)
let get_published_slot_headers (cctxt : Tezos_rpc.Context.generic) ~level =
  let block = Int32.to_string level in
  cctxt#call_service published_slot_headers_service ((), block) None ()
