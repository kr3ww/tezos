(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

(* The set of supported RPCs depends on the chain family. The
   ['f rpc_server_family] GADT keeps track of that dependency. *)

type 'f rpc_server_family =
  | Single_chain_node_rpc_server :
      'f L2_types.chain_family
      -> 'f rpc_server_family

let check_rpc_server_config (type f) (rpc_server_family : f rpc_server_family)
    (config : Configuration.t) =
  match (rpc_server_family, config.experimental_features.rpc_server) with
  | Single_chain_node_rpc_server Michelson, Dream ->
      Result_syntax.tzfail Node_error.Dream_rpc_tezlink
  | _ -> Result_syntax.return_unit
