(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
(* Copyright (c) 2024 Functori <contact@functori.com>                        *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Smart Optimistic Rollups: Etherlink Sequencer + DAL, flooded by floodgate
   Requirement:  make -f etherlink.mk build
                 make -f etherlink.mk octez-dsn-node
                 ./scripts/install_dal_trusted_setup.sh
                 make build-floodgate
   Invocation:   dune exec etherlink/tezt/tests/main.exe -- --file floodgate_sequencer.ml
*)

open Setup

let register_test =
  register_test_for_kernels
    ~__FILE__
    ~enable_dal:true
    ~threshold_encryption:false

(** Test launching floodgate targeted at a sequencer. *)
let test_run_floodgate =
  register_test
    ~tags:["evm"; "sequencer"; "floodgate"]
    ~title:"Floodgate launch"
  @@ fun {sequencer; _} _protocol ->
  let* () = Evm_node.wait_for_blueprint_applied sequencer 1 in
  let* () = Floodgate.run ~endpoint:(Evm_node.endpoint sequencer) ~index:0 () in
  let* () = Evm_node.wait_for_blueprint_applied sequencer 20 in
  unit

let protocols = Protocol.all

let () = test_run_floodgate protocols
