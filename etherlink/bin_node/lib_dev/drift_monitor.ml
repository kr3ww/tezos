(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

let last_observed_drift_ref = ref Z.zero

let last_observed_drift () = !last_observed_drift_ref

let run ~(evm_node_endpoint : Services_backend_sig.endpoint)
    get_next_blueprint_number =
  let rec aux () =
    let open Ethereum_types in
    let open Lwt_result_syntax in
    let*! () = Lwt_unix.sleep 60. in
    let*! (Qty next_blueprint_number) = get_next_blueprint_number () in
    let* (Qty remote_head) =
      match evm_node_endpoint with
      | Rpc evm_node_endpoint ->
          Batch.call
            (module Rpc_encodings.Block_number)
            ~keep_alive:true
            ~evm_node_endpoint
            ()
      | Websocket ws_client ->
          Websocket_client.send_jsonrpc
            ws_client
            (Call ((module Rpc_encodings.Block_number), ()))
    in
    (last_observed_drift_ref := Z.(sub remote_head (pred next_blueprint_number))) ;
    aux ()
  in
  aux ()
