(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2021 Nomadic Labs <contact@nomadic-labs.com>                *)
(*                                                                           *)
(* Permission is hereby granted, free of charge, to any person obtaining a   *)
(* copy of this software and associated documentation files (the "Software"),*)
(* to deal in the Software without restriction, including without limitation *)
(* the rights to use, copy, modify, merge, publish, distribute, sublicense,  *)
(* and/or sell copies of the Software, and to permit persons to whom the     *)
(* Software is furnished to do so, subject to the following conditions:      *)
(*                                                                           *)
(* The above copyright notice and this permission notice shall be included   *)
(* in all copies or substantial portions of the Software.                    *)
(*                                                                           *)
(* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR*)
(* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,  *)
(* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL   *)
(* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER*)
(* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING   *)
(* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER       *)
(* DEALINGS IN THE SOFTWARE.                                                 *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Shell / Cache
   Invocation:   dune exec tezt/tests/main.exe -- --file cache_cache.ml
   Subject:      Check cache('s cache) consistency.
*)

let team = Tag.layer1

(* Check that annotations in contracts do not break cache consistency. *)
let cache_annotation_consistency =
  Protocol.register_test
    ~__FILE__
    ~title:"cache annotation consistency"
    ~tags:[team; "protocol_cache"; "cache"; "node"; "baker"]
  @@ fun protocol ->
  let* node, client = Client.init_with_protocol `Client ~protocol () in
  let data_dir = Node.data_dir node in
  let wait_injection = Node.wait_for_request ~request:`Inject node in
  let* _alias, contract_hash =
    Client.originate_contract_at
      ~init:"{}"
      ~amount:Tez.zero
      ~src:"bootstrap1"
      ~burn_cap:Tez.one
      client
      ["mini_scenarios"; "cache_consistency"]
      protocol
  in
  let* () = wait_injection in
  (* We use [context_path] to ensure the baker will not use the
     preapply RPC. Indeed, this test was introduced because of a bug
     that happens when the baker does not use the preapply RPC. *)
  let* () = Client.bake_for_and_wait ~context_path:data_dir client in
  let wait_injection = Node.wait_for_request ~request:`Inject node in
  let* (`OpHash _todo) =
    Operation.inject_contract_call
      ~amount:0
      ~source:Constant.bootstrap1
      ~dest:contract_hash
      ~entrypoint:"renew"
      ~arg:(`Michelson "Unit")
      client
  in
  let* () = wait_injection in
  let* () = Client.bake_for_and_wait ~context_path:data_dir client in
  let wait_injection = Node.wait_for_request ~request:`Inject node in
  let* (`OpHash _op_hash) =
    Operation.inject_contract_call
      ~amount:0
      ~source:Constant.bootstrap1
      ~dest:contract_hash
      ~entrypoint:"keep"
      ~arg:(`Michelson "Unit")
      client
  in
  let* () = wait_injection in
  Client.bake_for_and_wait ~context_path:data_dir client

let singleprocess_reorg =
  Protocol.register_test
    ~__FILE__
    ~title:"cache consistency on singleprocess reorg"
    ~tags:[team; "protocol_cache"; "singleprocess"; "reorg"]
  @@ fun protocol ->
  let minimal_block_delay = 5 in
  let* parameter_file =
    Protocol.write_parameter_file
      ~base:(Either.Right (protocol, Some Constants_mainnet))
      [(["minimal_block_delay"], `String (string_of_int minimal_block_delay))]
  in
  let* node1, client1 =
    Client.init_with_protocol
      ~nodes_args:[Synchronisation_threshold 0]
      ~protocol
      ~timestamp:Now
      ~parameter_file
      `Client
      ()
  in
  let* node2, _client2 =
    Client.init_with_node
      ~nodes_args:[Singleprocess; Synchronisation_threshold 0]
      `Client
      ()
  in
  let error_events =
    [
      "block_validation_inconsistent_cache.v0";
      "application_failure_after_validation.v0";
      "validation_failure.v0";
      "application_failure.v0";
    ]
  in
  List.iter
    (fun name ->
      let fail_on_event event =
        if event.Node.name = name then
          Test.fail "Received an inconsistent hash while validating a block"
      in
      Node.on_event node1 fail_on_event ;
      Node.on_event node2 fail_on_event)
    error_events ;
  Log.info
    "Connecting nodes and waiting for the activation block to be propagated" ;
  let* () = Client.Admin.connect_address ~peer:node2 client1 in
  let* (_level : int) = Node.wait_for_level node2 1 in
  Log.info "Proposing a new block with round 0" ;
  let* () = Client.propose_for ~minimal_timestamp:false ~key:[] client1 in
  let* (_level : int) = Node.wait_for_level node1 2 in
  let* (_level : int) = Node.wait_for_level node2 2 in
  Log.info "Waiting until we are sure to repropose a block at the same level..." ;
  let* () = Lwt_unix.sleep (float minimal_block_delay) in
  let wait_for_reorg_event node =
    Node.wait_for node "branch_switch.v0" (fun _ -> Some ())
  in
  let waiter = Lwt.join (List.map wait_for_reorg_event [node1; node2]) in
  Log.info "Bake a block on a different branch" ;
  let* () = Client.bake_for ~minimal_timestamp:false ~keys:[] client1 in
  Log.info "Waiting for both node to switch heads" ;
  let* () = waiter in
  Log.info "Baking block at level 3" ;
  let* () = Client.bake_for ~minimal_timestamp:false ~keys:[] client1 in
  Log.info "Waiting for both nodes to increase their head" ;
  let* (_level : int) = Node.wait_for_level node1 3 in
  let* (_level : int) = Node.wait_for_level node2 3 in
  unit

let cache_poisoning =
  Protocol.register_test
    ~__FILE__
    ~title:"Reproduce cache poisoning error"
    ~supports:Protocol.(From_protocol 25)
    ~tags:["wip"]
  @@ fun protocol ->
  let* parameter_file =
    Protocol.write_parameter_file
      ~base:(Right (protocol, None))
      (* Diminish some contants to have frequent context GC *)
      [(["blocks_per_cycle"], `Int 2); (["nonce_revelation_threshold"], `Int 1)]
  in
  let* node, client =
    Client.init_with_protocol
      `Client
      ~protocol
      ~parameter_file
      ~timestamp:Now
      ~event_level:`Debug
      ~nodes_args:
        Node.
          [
            Synchronisation_threshold 0;
            Connections 1;
            History_mode (Rolling (Some 50));
          ]
      ()
  in
  (*   Node.log_events node ; *)
  let* _ = Node.wait_for_level node 1 in
  let poison_contract_code =
    {|
      parameter unit;
      storage (big_map int int);
      code {
             CDR ;
             LAMBDA (big_map int int) unit { DROP ; UNIT } ;
             SWAP ;
             EXEC ;
             DROP ;
             EMPTY_BIG_MAP int int ;
             NIL operation ;
             PAIR
           }
    |}
  in
  let* poison_contract_id =
    Client.originate_contract
      ~alias:"poison"
      ~amount:Tez.zero
      ~src:Constant.bootstrap1.alias
      ~prg:poison_contract_code
      ~init:"{}"
      ~burn_cap:Tez.one
      client
  in
  let* () = Client.bake_for ~keys:[] client in
  Log.info "Contract originated at %s" poison_contract_id ;
  (* Generates 128KB of data per call to force context GC to actually move data *)
  let noise_contract_code =
    {|
      parameter int;
      storage (big_map int bytes);
      code {
             UNPAIR;
             # Start with 32 bytes of zeros
             PUSH bytes 0x0000000000000000000000000000000000000000000000000000000000000000;

             # Loop 10 times: 32B * 2^10 = 32KB
             # We push a list of 10 Units and ITER over it to double the bytes 10 times.
             PUSH (list unit) {Unit;Unit;Unit;Unit;Unit;Unit;Unit;Unit;Unit;Unit};
             ITER { DROP ; DUP ; CONCAT } ;

             # Store in Big Map at index 'parameter'
             SOME; SWAP; UPDATE;
             NIL operation; PAIR
           }
    |}
  in
  let* noise_contract_id =
    Client.originate_contract
      ~alias:"noise"
      ~amount:Tez.zero
      ~src:Constant.bootstrap1.alias
      ~prg:noise_contract_code
      ~init:"{}"
      ~burn_cap:(Tez.of_int 40)
      client
  in
  Log.info "Contract originated at %s" noise_contract_id ;
  let* () = Client.bake_for_and_wait ~keys:[] client in
  (* Call the poison contract to cache the script *)
  let* () =
    Client.transfer
      ~amount:Tez.zero
      ~giver:Constant.bootstrap1.alias
      ~receiver:poison_contract_id
      ~arg:"Unit"
      ~burn_cap:Tez.one
      client
  in
  let* () = Client.bake_for_and_wait ~keys:[] client in
  (* Flood the context by calling the noise contract multiple times.
     20 calls * 32KB = ~TODO MB of new data appended to the pack file.
     This ensures that when GC runs, it does significantly moves data from the
     suffix file *)
  let* () =
    Lwt_list.iter_s
      (fun i ->
        let* () =
          Client.transfer
            ~amount:Tez.zero
            ~giver:Constant.bootstrap1.alias
            ~receiver:noise_contract_id
            ~arg:(string_of_int i)
            ~burn_cap:(Tez.of_int 40)
            ~storage_limit:35000 (* allowing 35KB per call *)
            client
        in
        Client.bake_for_and_wait ~keys:[] client)
      (List.init 20 (fun x -> x))
  in
  (* Call the poisoned contract again. This time the script is expected to be
     fetched from cache and the block application is expected to fail. *)
  let* () =
    Client.transfer
      ~amount:Tez.zero
      ~giver:Constant.bootstrap1.alias
      ~receiver:poison_contract_id
      ~arg:"Unit"
      ~burn_cap:Tez.one
      client
  in
  let* level = Client.bake_for_and_wait_level ~keys:[] client in
  let* node2, client2 =
    Client.init_with_node
      ~nodes_args:Node.[Synchronisation_threshold 0; Connections 1]
      `Client
      ()
  in
  let* () = Client.Admin.connect_address ~peer:node client2 in
  let* () = Client.Admin.connect_address ~peer:node2 client in
  Log.info "Node2 is connected, waiting for him to bootstrap" ;
  let* _ = Node.wait_for_level node2 level in
  unit

let register ~protocols =
  cache_annotation_consistency protocols ;
  singleprocess_reorg protocols ;
  cache_poisoning protocols
