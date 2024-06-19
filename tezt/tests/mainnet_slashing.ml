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

let mainnet_node ~snapshot_path =
  let _node =
    Node.init ~snapshot:(snapshot_path, false) ~patch_config:print_config
  in
  Lwt.return_unit

let register ~protocols:_ =
  Test.register
    ~__FILE__
    ~title:"mainnet slashing"
    ~tags:["protocol"; "slashing"]
  @@ fun () ->
  mainnet_node
    ~snapshot_path:"~/tezos-snapshots/pre_migration_cycle_749.rolling"
