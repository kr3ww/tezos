(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2024 Nomadic Labs <contact@nomadic-labs.com>                *)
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
   Component:    ???
   Invocation:   dune exec tezt/tests/main.exe -- --file operation_liveness.ml
   Subject:      ??
*)

let check_mempool ?validated ?branch_delayed ?branch_refused ?refused ?outdated
    ?unprocessed client =
  let* mempool = Mempool.get_mempool client in
  return
    (Mempool.check_mempool
       ?validated
       ?branch_delayed
       ?branch_refused
       ?refused
       ?outdated
       ?unprocessed
       mempool)

(* Copy-pasted from tenderbake.ml. *)
let baker_at_round_n ?level round client =
  let* json =
    Client.RPC.call client @@ RPC.get_chain_block_helper_baking_rights ?level ()
  in
  match JSON.(json |=> round |-> "delegate" |> as_string_opt) with
  | Some delegate_id -> return delegate_id
  | None ->
      Test.fail
        "Could not find the baker at round %d for level %s"
        round
        (match level with None -> "head" | Some level -> string_of_int level)

let wait_for_branch_switch node level =
  let filter json =
    match JSON.(json |-> "level" |> as_int_opt) with
    | Some l when l = level -> Some ()
    | Some _ -> None
    | None -> None
  in
  Node.wait_for node "branch_switch.v0" filter

let get_maxopttl_constant client =
  let* constants =
    Client.RPC.call client @@ RPC.get_chain_block_context_constants ()
  in
  let max_op_ttl =
    JSON.(constants |-> "max_operations_time_to_live" |> as_int)
  in
  return max_op_ttl

let operation_liveness_reorg =
  Protocol.register_test
    ~__FILE__
    ~title:"Check operation liveness reorg"
    ~tags:[Tag.layer1; "shell"; "liveblocks"; "operations"; "reorg"]
  @@ fun protocol ->
  let nodes_args = Node.[Synchronisation_threshold 0; Connections 1] in
  let* node1, client1 =
    Client.init_with_protocol
      ~event_sections_levels:[("node.store", `Debug)]
      ~protocol
      ~nodes_args
      `Client
      ()
  in
  let* node2, client2 = Client.init_with_node ~nodes_args `Client () in
  let* () =
    Client.Admin.connect_address ~endpoint:(Node node1) ~peer:node2 client1
  in
  let* maxopttl = get_maxopttl_constant client1 in
  let dest = Constant.bootstrap2 in
  let fee = 1_000 in
  let* () =
    repeat (maxopttl + 1) (fun () -> Client.bake_for_and_wait client1)
  in

  Log.info "Disconnect node2 to create the fork" ;
  let* current_level = Node.get_level node1 in
  let* _ = Node.wait_for_level node2 current_level in
  let* node2_identity = Node.wait_for_identity node2 in
  let* () =
    Client.Admin.kick_peer ~endpoint:(Node node1) ~peer:node2_identity client1
  in

  (* Baking 1 more block on each node so that block 3 is the oldest
     live block, and thus, block 2 is the most recent
     non-liveblock. *)

  (* Node 1 progresses on a branch with a low fitness. *)
  let* baker_low_round =
    baker_at_round_n ~level:(current_level + 1) 0 client1
  in
  let* () = Client.bake_for_and_wait ~keys:[baker_low_round] client1 in

  (* Node 2 progresses on a branch with a high fitness. *)
  let* baker_high_round =
    baker_at_round_n ~level:(current_level + 1) 1 client2
  in
  let* () = Client.bake_for_and_wait ~keys:[baker_high_round] client2 in

  let* block_2_hash =
    Client.RPC.call client1 @@ RPC.get_chain_block_hash ~block:"2" ()
  in
  (* Creating op targeting a block that is not live anymore. *)
  let* non_live_op =
    Operation.Manager.(
      operation
        ~branch:block_2_hash
        ~signer:Constant.bootstrap1
        [make ~source:Constant.bootstrap1 ~fee @@ transfer ~dest ()])
      client1
  in
  Log.info "Injecting op targetting a non-liveblock (forced)" ;
  let* (`OpHash non_live_op) =
    Operation.inject ~force:true non_live_op client1
  in
  Log.info "Operation %s injected on a non-liveblock" non_live_op ;
  (* Creating op targeting a block that is live. *)
  let* block_3_hash =
    Client.RPC.call client1 @@ RPC.get_chain_block_hash ~block:"3" ()
  in
  let* live_op =
    Operation.Manager.(
      operation
        ~branch:block_3_hash
        ~signer:Constant.bootstrap2
        [make ~source:Constant.bootstrap2 ~fee @@ transfer ~dest ()])
      client1
  in
  Log.info "Injecting op targetting a liveblock" ;
  let* (`OpHash live_op) = Operation.inject live_op client1 in
  Log.info "Operation %s injected on a liveblock" live_op ;
  let* () = check_mempool ~validated:[non_live_op; live_op] client1 in

  (* Creating op targeting a block that is not live. *)
  let* block_1_hash =
    Client.RPC.call client1 @@ RPC.get_chain_block_hash ~block:"1" ()
  in
  let* lol_op =
    Operation.Manager.(
      operation
        ~branch:block_1_hash
        ~signer:Constant.bootstrap2
        [make ~source:Constant.bootstrap2 ~fee @@ transfer ~dest ()])
      client1
  in
  Log.info "------ Injecting op targetting a non-liveblock" ;
  let* _, _ =
    Operation.inject_and_capture2_stderr
      ~rex:
        (rex
           {|Operation ([\w\d]+) is branched on a block ([\w\d]+) which is too old|})
      lol_op
      client1
  in

  Log.info "Reconnect nodes" ;
  let wait_switch = wait_for_branch_switch node1 (current_level + 1) in
  let* () =
    Client.Admin.connect_address ~endpoint:(Node node1) ~peer:node2 client1
  in
  Log.info
    "Waiting for the branch swith on node1 (level %d round>0)"
    (current_level + 1) ;
  let* () = wait_switch in
  let* mempool = Mempool.get_mempool client1 in
  Check.(
    (List.mem live_op mempool.validated = true)
      bool
      ~error_msg:(sf "%s not found in validated operations" live_op)) ;
  Check.(
    (List.mem non_live_op mempool.validated = false)
      bool
      ~error_msg:(sf "%s was found in validated operations" non_live_op)) ;

  Log.info "------ AFTER SWITCH Injecting op targetting a non-liveblock" ;
  let* _, _ =
    Operation.inject_and_capture2_stderr
      ~rex:
        (rex
           {|Operation ([\w\d]+) is branched on a block ([\w\d]+) which is too old|})
      lol_op
      client1
  in

  unit

let operation_liveness =
  Protocol.register_test
    ~__FILE__
    ~title:"Check operation liveness"
    ~tags:[Tag.layer1; "shell"; "liveblocks"; "operations"]
  @@ fun protocol ->
  let nodes_args = Node.[Synchronisation_threshold 0; Connections 1] in
  let* _node1, client1 =
    Client.init_with_protocol
      ~event_sections_levels:[("node.store", `Debug)]
      ~protocol
      ~nodes_args
      `Client
      ()
  in
  let* maxopttl = get_maxopttl_constant client1 in
  let source = Constant.bootstrap1 in
  let signer = Constant.bootstrap1 in
  let dest = Constant.bootstrap2 in
  let fee = 1_000 in
  (* Baking (maxopttl + 1) blocks so that block 2 is the oldest live
     block, and thus, block 1 is the most recent non-liveblock. *)
  let* () =
    repeat (maxopttl + 1) (fun () -> Client.bake_for_and_wait client1)
  in
  let* block_1_hash =
    Client.RPC.call client1 @@ RPC.get_chain_block_hash ~block:"1" ()
  in

  (* Creating op targeting a block that is not live anymore. *)
  let* non_live_op =
    Operation.Manager.(
      operation
        ~branch:block_1_hash
        ~signer
        [make ~source ~fee @@ transfer ~dest ()])
      client1
  in
  Log.info "Injecting op targetting a non-liveblock (expected to fail)" ;
  let* _, _ =
    Operation.inject_and_capture2_stderr
      ~rex:
        (rex
           {|Operation ([\w\d]+) is branched on a block ([\w\d]+) which is too old|})
      non_live_op
      client1
  in

  (* Creating op targeting a block that is live. *)
  let* block_2_hash =
    Client.RPC.call client1 @@ RPC.get_chain_block_hash ~block:"2" ()
  in
  let* live_op =
    Operation.Manager.(
      operation
        ~branch:block_2_hash
        ~signer
        [make ~source ~fee @@ transfer ~dest ()])
      client1
  in
  Log.info "Injecting op targetting a liveblock" ;
  let* (`OpHash live_op) = Operation.inject live_op client1 in
  let* () = check_mempool ~validated:[live_op] client1 in

  Log.info
    "Bake an empty block to avoid %s to get included in the block"
    live_op ;
  let* () =
    let empty_mempool_file = Client.empty_mempool_file () in
    Client.bake_for_and_wait
      ~mempool:empty_mempool_file
      ~ignore_node_mempool:true
      client1
  in
  Log.info "Check that %s was dropped " live_op ;
  let* () = check_mempool client1 in
  unit

let register ~protocols =
  operation_liveness protocols ;
  operation_liveness_reorg protocols
