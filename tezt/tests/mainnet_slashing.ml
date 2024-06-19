(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component: Slashing
   Invocation: dune exec tezt/tests/main.exe -- -f mainnet_slashing.ml
   Subject: Tests slashing on mainnet context
*)

let print_config (js : JSON.t) =
  Log.info
    "config : %a"
    (fun ppf json -> Format.fprintf ppf "%s" (JSON.encode json))
    js ;
  js

let mainnet_node ~env ~data_dir_path =
  let node =
    Node.create
      ~env
      [Network "mainnet"; Synchronisation_threshold 0; No_bootstrap_peers]
  in
  let* () = Node.data_dir_import node data_dir_path in
  Lwt.return node

let client_with_yes_wallet ~env ~node ~yes_wallet_dir =
  let* client = Client.init ~env ~endpoint:(Node node) () in
  let* () = Client.overwrite_wallet ~path:yes_wallet_dir client in
  Lwt.return client

let run ~data_dir_path ~yes_wallet_dir =
  let env =
    String_map.add
      "LD_PRELOAD"
      "/usr/lib/x86_64-linux-gnu/faketime/libfaketime.so.1"
    @@ String_map.add "FAKETIME" "+30d"
    @@ String_map.add "TEZOS_LOG" "* -> debug"
    @@ String_map.empty
  in
  let* node = mainnet_node ~env ~data_dir_path in
  let* client = client_with_yes_wallet ~env ~node ~yes_wallet_dir in
  let* () = Node.run node [] in
  let* () = Node.wait_for_ready node in
  let* _ = Client.RPC.call client (RPC.get_chain_block_header ()) in
  let* _ =
    Client.RPC.call client (RPC.get_chain_block_helper_current_level ())
  in
  let* () = Client.bake_for ~keys:[] ~force:true client in
  let* _ =
    Client.RPC.call client (RPC.get_chain_block_helper_current_level ())
  in
  ignore client ;
  Lwt.return_unit

let register ~protocols:_ =
  Test.register
    ~__FILE__
    ~title:"mainnet slashing"
    ~tags:["protocol"; "slashing"]
  @@ fun () ->
  run
    ~data_dir_path:"/home/julien/tezos-storage/pre_migration_cycle_749"
    ~yes_wallet_dir:"/home/julien/tezos-storage/pre_migration_cycle_749.wallet"
