(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2025 Nomadic Labs. <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Baker
   Invocation:   dune exec tezt/tests/main.exe -- --file rbthwga.ml
   Subject:      Blabla
*)

let team = Tag.layer1

let check_operation_scenario_otel =
  Protocol.register_test
    ~__FILE__
    ~title:"check an operation life with opentelemetry"
    ~tags:[team; "node"; "operation"]
    ~supports:Protocol.(From_protocol 025)
    ~uses:(fun _protocol -> [Constant.octez_agnostic_baker])
  @@ fun protocol ->
  let* parameter_file =
    Protocol.write_parameter_file
      ~base:(Right (protocol, None))
      [(["consensus_threshold_size"], `Int 256)]
  in
  (* let env = *)
  let* node1, client1 =
    Client.init_with_protocol
      `Client
      ~protocol
      ~parameter_file
      ~timestamp:Now
      ~nodes_args:Node.[Connections 1; Synchronisation_threshold 0]
      ()
  in
  Tezt.Log.info "Node 1 initialised" ;
  let* node2, client2 =
    Client.init_with_node
      `Client
      ~nodes_args:Node.[Connections 1; Synchronisation_threshold 0]
      ()
  in
  Tezt.Log.info "Node 2 initialised" ;
  let* () = Client.Admin.connect_address ~peer:node1 client2 in
  let* () = Client.Admin.connect_address ~peer:node2 client1 in
  Tezt.Log.info "Nodes connected" ;

  let* _ = Node.wait_for_level node2 1 in

  Tezt.Log.info "Node 2 waited for level 1" ;

  (* Both nodes are synchronised *)
  let baker1 =
    Agnostic_baker.create
      ~node_version_check_bypass:true
      ~delegates:[Constant.bootstrap1.alias]
      node1
      client1
  in
  let baker2 =
    Agnostic_baker.create
      ~node_version_check_bypass:true
      ~delegates:
        [
          Constant.bootstrap2.alias;
          Constant.bootstrap3.alias;
          Constant.bootstrap4.alias;
          Constant.bootstrap5.alias;
        ]
      node2
      client2
  in

  Tezt.Log.info "Bakers initialised" ;

  let* () = Agnostic_baker.run baker1 in
  let* () = Agnostic_baker.run baker2 in

  Tezt.Log.info "Bakers running" ;

  let* _ = Node.wait_for_level node2 3 in

  Tezt.Log.info "Level 3 reached" ;

  let* () = Agnostic_baker.stop baker1 in
  let* () = Agnostic_baker.stop baker2 in
  Tezt.Log.info "All bakers were killed" ;
  let* hashes =
    Client.RPC.call client1
    @@ RPC.get_chain_block_operation_hashes_of_validation_pass 0
  in
  Tezt.Check.(
    (List.length hashes = 5)
      int
      ~error_msg:
        "List of validation hashes doesn't have the proper size. Expected %R, \
         got %L") ;
  Tezt.Log.info "Everything's fine 󰈸" ;
  unit

let register ~protocols = check_operation_scenario_otel protocols
