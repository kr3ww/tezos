(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(*****************************************************************************)

module Parameters = struct
  type mode = Bundler of {endpoint : string} | Sequencer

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
    ?(rpc_port = Port.fresh ()) ~endpoint () =
  let server_addr = Format.asprintf "%s:%d" rpc_addr rpc_port in
  (* address: 0x93a831bb4d09873b2dc49eccfe74dd63b16ddd7c
     publicKey: 0xa1c077c2cffa20f603461e927b0d80992b4f03de775ba0aad33da0e06a868e33ee794a320bc236ef855982e7ed0013a855bee90c519ea2c0b1c46b5a675c2c7e
     privateKey: 0x76c69bd870bb84ee176ace3cccd5932178d5c69ef2c0579fad079291600f9fab *)
  let arguments =
    [
      "bundler";
      "--rpc-address";
      server_addr;
      "--sequencer-url";
      endpoint;
      "--ethereum-public-key";
      "0xa1c077c2cffa20f603461e927b0d80992b4f03de775ba0aad33da0e06a868e33ee794a320bc236ef855982e7ed0013a855bee90c519ea2c0b1c46b5a675c2c7e";
      "--ethereum-private-key";
      "0x76c69bd870bb84ee176ace3cccd5932178d5c69ef2c0579fad079291600f9fab";
      "--master-public-key";
      "150,68,214,90,4,223,13,190,216,236,19,224,77,174,100,235,183,84,56,196,19,108,163,112,237,115,202,20,66,149,65,192,34,51,76,247,193,242,50,232,191,92,37,72,5,105,9,195";
    ]
  in
  let persistent_state =
    Parameters.
      {arguments; rpc_addr; rpc_port; mode = Bundler {endpoint}; runner}
  in
  let bundler =
    create ~path:(Uses.path Constant.octez_dsn_node) persistent_state
  in
  bundler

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

let endpoint (dsn_node : t) =
  Format.sprintf
    "http://%s:%d"
    dsn_node.persistent_state.rpc_addr
    dsn_node.persistent_state.rpc_port

let start daemon =
  run daemon Parameters.{ready = true} daemon.persistent_state.arguments
