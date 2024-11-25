(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module Parameters = struct
  type mode =
    | Bundler of {endpoint : string; private_key : string; address : string}
    | Sequencer

  type persistent_state = {
    arguments : string list;
    rpc_addr : string;
    rpc_port : int;
    mode : mode;
    runner : Runner.t option;
  }

  type session_state = {mutable ready : bool}

  let base_default_name = "dsn_node"

  let default_colors = Log.Color.[|FG.red; FG.blue; FG.yellow; FG.green|]
end

include Daemon.Make (Parameters)

let bundler ?runner ?(rpc_addr = Constant.default_host)
    ?(rpc_port = Port.fresh ()) ?(enable_batch_mode = false) ~endpoint () =
  let server_addr = Format.asprintf "%s:%d" rpc_addr rpc_port in
  let* wallets = Cast.gen_wallets ~number:1 () in
  let wallet = List.nth wallets 0 in

  let arguments =
    [
      "bundler";
      "--rpc-address";
      server_addr;
      "--sequencer-url";
      endpoint;
      "--ethereum-address";
      wallet.address;
      "--ethereum-private-key";
      wallet.private_key;
      "--master-public-key";
      "150,68,214,90,4,223,13,190,216,236,19,224,77,174,100,235,183,84,56,196,19,108,163,112,237,115,202,20,66,149,65,192,34,51,76,247,193,242,50,232,191,92,37,72,5,105,9,195";
    ]
    @ if enable_batch_mode then ["--enable-batch-mode"] else []
  in
  let persistent_state =
    Parameters.
      {
        arguments;
        rpc_addr;
        rpc_port;
        mode =
          Bundler
            {
              endpoint;
              private_key = wallet.private_key;
              address = wallet.address;
            };
        runner;
      }
  in
  let bundler =
    create ~path:(Uses.path Constant.octez_dsn_node) persistent_state
  in
  return bundler

let bundler_private_key (node : t) =
  match node.persistent_state.mode with
  | Bundler {private_key; _} -> private_key
  | Sequencer -> raise @@ Invalid_argument "expected a bundler node"

let bundler_address (node : t) =
  match node.persistent_state.mode with
  | Bundler {address; _} -> address
  | Sequencer -> raise @@ Invalid_argument "expected a bundler node"

let sequencer ?runner ?(rpc_addr = Constant.default_host)
    ?(rpc_port = Port.fresh ()) () =
  let server_addr = Format.asprintf "%s:%d" rpc_addr rpc_port in
  let arguments = ["sequencer"; "--rpc-address"; server_addr] in
  let persistent_state =
    Parameters.{arguments; rpc_addr; rpc_port; mode = Sequencer; runner}
  in
  let sequencer =
    create ~path:(Uses.path Constant.octez_dsn_node) persistent_state
  in
  sequencer

(* let keyholder index () =
   let arguments = ["keyholder"; "--index"; string_of_int index] in
   let persistent_state =
     Parameters.
       {
         arguments;
         rpc_addr = Constant.default_host;
         rpc_port = 9200 + index;
         mode = Sequencer;
         runner = None;
       }
   in
   create ~path:(Uses.path Constant.octez_dsn_node) persistent_state *)

let endpoint (dsn_node : t) =
  Format.sprintf
    "http://%s:%d"
    dsn_node.persistent_state.rpc_addr
    dsn_node.persistent_state.rpc_port

let start daemon =
  run daemon Parameters.{ready = true} daemon.persistent_state.arguments
