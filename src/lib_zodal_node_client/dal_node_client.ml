(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Faithful sibling of the KZG node's [Dal_node_client]
   ([src/lib_dal_node/dal_node_client.ml]): a thin RPC client for a consumer
   (the smart rollup node) to call the ZODA DAL node.

   Only the {b proof} call is ZODA-typed and therefore needs a sibling here: the
   ZODA [get_slot_page_proof] returns a ZODA [Cryptobox.page_proof], whereas the
   crypto-agnostic [get_slot_pages] (a [bytes list]) is served on a path/wire
   shape identical to the KZG node's, so the rollup node reaches the ZODA node
   through its existing (KZG) [Dal_node_client.get_slot_pages] unchanged (ZODA
   step 14, [dal-pq-notes/step-14-rollup-page-proof.md]). *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

class type cctxt = object
  inherit Tezos_rpc.Context.generic
end

class unix_cctxt ~rpc_config : cctxt =
  object
    inherit
      Tezos_rpc_http_client_unix.RPC_client_unix.http_ctxt
        rpc_config
        (Tezos_rpc_http.Media_type.Command_line.of_command_line
           rpc_config.media_type)
  end

let make_unix_cctxt endpoint =
  let rpc_config =
    {Tezos_rpc_http_client_unix.RPC_client_unix.default_config with endpoint}
  in
  new unix_cctxt ~rpc_config

let call (cctxt : #cctxt) = cctxt#call_service

(** [get_slot_page_proof cctxt slot_id page_index] asks the ZODA DAL node for
    the proof that page [page_index] belongs to the slot with id [slot_id].
    Faithful sibling of the KZG node's [get_slot_page_proof]. *)
let get_slot_page_proof cctxt (slot_id : Types.slot_id) page_index =
  call
    cctxt
    Services.get_slot_page_proof
    ((((), slot_id.published_level), slot_id.slot_index), page_index)
    ()
    ()
