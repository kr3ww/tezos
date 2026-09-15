(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Smart rollup node (sandbox mode)
   Invocation:   dune exec tezt/tests/main.exe -- --file sc_rollup_sandbox.ml
   Subject:      The sandbox mode of the smart rollup node: the node runs
                 against a mock Layer 1 node it serves itself, inbox messages
                 are injected and blocks baked through RPCs.
*)

(* Level of the head of a freshly created mock chain: the rollup is originated
   at level 2 and one empty block follows. *)
let initial_level = 3

let hello = "Hello"

let hello_hex = Hex.(of_string hello |> show)

let sandbox_rpc node rpc =
  RPC_core.call (Sc_rollup_node.mock_l1_endpoint node) rpc

let inject node messages =
  sandbox_rpc node (Sc_rollup_rpc.post_sandbox_l1_inbox_injection messages)

let mempool node = sandbox_rpc node (Sc_rollup_rpc.get_sandbox_l1_mempool ())

let bake ?timestamp node =
  sandbox_rpc node (Sc_rollup_rpc.post_sandbox_l1_bake ?timestamp ())

let tezos_level node =
  let* json =
    Sc_rollup_node.RPC.call node (Sc_rollup_rpc.get_global_tezos_level ())
  in
  return (JSON.as_int json)

let register_test ~title ~tags ?(uses_client = false) f =
  Test.register
    ~__FILE__
    ~title:("Smart rollup sandbox: " ^ title)
    ~tags:(["smart_rollup"; "sandbox"; "rollup_node"] @ tags)
    ~uses:[Constant.octez_smart_rollup_node]
    ~uses_node:false
    ~uses_client (* [Client.create] also refers to the admin client binary. *)
    ~uses_admin_client:uses_client
    f

let arith_boot_sector_file () =
  let file = Temp.file "boot_sector" in
  write_file file ~contents:"0" ;
  file

let start_sandbox ?block_time ?auto_bake ?commitment_period () =
  let boot_sector_file = arith_boot_sector_file () in
  let node = Sc_rollup_node.create_sandbox ~kind:"arith" () in
  let* () =
    Sc_rollup_node.run_sandbox
      ~boot_sector_file
      ?block_time
      ?auto_bake
      ?commitment_period
      node
      []
  in
  let* (_ : int) = Sc_rollup_node.wait_for_level node initial_level in
  return node

let test_inject_and_bake () =
  register_test ~title:"inject and bake" ~tags:["inject"; "bake"] @@ fun () ->
  let* node = start_sandbox () in
  let* level = tezos_level node in
  Check.((level = initial_level) int ~error_msg:"expected level %R, got %L") ;
  Log.info "Injecting one message" ;
  let* hashes, pending = inject node [hello] in
  Check.((pending = 1) int ~error_msg:"expected %R pending message, got %L") ;
  let* pending_operations = mempool node in
  let pending_hashes =
    List.map (fun op -> JSON.(op |-> "hash" |> as_string)) pending_operations
  in
  Check.(
    (pending_hashes = hashes)
      (list string)
      ~error_msg:"expected the mempool to contain %R, got %L") ;
  Log.info "Baking a block" ;
  let* baked_level, num_messages = bake node in
  Check.(
    (baked_level = initial_level + 1)
      int
      ~error_msg:"expected baked level %R, got %L") ;
  Check.(
    (num_messages = 1) int ~error_msg:"expected %R message in block, got %L") ;
  let* pending_operations = mempool node in
  Check.is_true
    ~__LOC__
    (List.is_empty pending_operations)
    ~error_msg:"expected an empty mempool after baking" ;
  let* (_ : int) = Sc_rollup_node.wait_for_level node baked_level in
  let* block =
    Sc_rollup_node.RPC.call node
    @@ Sc_rollup_rpc.get_global_block ~block:(string_of_int baked_level) ()
  in
  Check.(
    (block.Sc_rollup_rpc.level = baked_level)
      int
      ~error_msg:"expected block level %R, got %L") ;
  (* The injected message plus the three messages the protocol adds to every
     inbox level (start of level, info per level, end of level). *)
  Check.(
    (List.compare_length_with block.messages 4 = 0)
      int
      ~error_msg:"expected %R messages in the block, got %L") ;
  Check.is_true
    ~__LOC__
    (List.exists (fun m -> m =~ rex hello_hex) block.messages)
    ~error_msg:"the injected message is not in the block" ;
  Log.info "Baking an empty block" ;
  let* baked_level, num_messages = bake node in
  Check.(
    (baked_level = initial_level + 2)
      int
      ~error_msg:"expected baked level %R, got %L") ;
  Check.((num_messages = 0) int ~error_msg:"expected %R messages, got %L") ;
  let* (_ : int) = Sc_rollup_node.wait_for_level node baked_level in
  let* level = tezos_level node in
  Check.((level = baked_level) int ~error_msg:"expected level %R, got %L") ;
  unit

let test_commitments () =
  register_test ~title:"commitments" ~tags:["commitment"] @@ fun () ->
  let commitment_period = 5 in
  let* node = start_sandbox ~commitment_period () in
  let* lcc =
    Sc_rollup_node.RPC.call node
    @@ Sc_rollup_rpc.get_global_last_cemented_commitment ()
  in
  let* genesis_block =
    Sc_rollup_node.RPC.call node @@ Sc_rollup_rpc.get_global_block ~block:"2" ()
  in
  Check.(
    (genesis_block.Sc_rollup_rpc.previous_commitment_hash = lcc.hash)
      string
      ~error_msg:"the genesis block's commitment %L is not the cemented one %R") ;
  Log.info "Baking blocks up to the end of the first commitment period" ;
  let target = 2 + commitment_period in
  let* () =
    repeat (target - initial_level) (fun () ->
        let* (_ : int * int) = bake node in
        unit)
  in
  let* (_ : int) = Sc_rollup_node.wait_for_level node target in
  let* {commitment; _} =
    Sc_rollup_node.RPC.call node
    @@ Sc_rollup_rpc.get_global_last_stored_commitment ()
  in
  Check.(
    (commitment.inbox_level = target)
      int
      ~error_msg:"expected a commitment for inbox level %R, got %L") ;
  unit

let test_restart () =
  register_test ~title:"restart on the same data directory" ~tags:["restart"]
  @@ fun () ->
  let* node = start_sandbox () in
  let* (_ : int * int) = bake node in
  let* (_ : int) = Sc_rollup_node.wait_for_level node (initial_level + 1) in
  Log.info "Injecting a message, then restarting the node" ;
  let* (_ : string list * int) = inject node [hello] in
  let* () = Sc_rollup_node.terminate node in
  let* () = Sc_rollup_node.run_sandbox node [] in
  let* level = tezos_level node in
  Check.(
    (level = initial_level + 1)
      int
      ~error_msg:"expected level %R after restart, got %L") ;
  let* baked_level, num_messages = bake node in
  Check.(
    (baked_level = initial_level + 2)
      int
      ~error_msg:"expected baked level %R, got %L") ;
  Check.(
    (num_messages = 1)
      int
      ~error_msg:"expected the %R message injected before the restart, got %L") ;
  let* (_ : int) = Sc_rollup_node.wait_for_level node baked_level in
  unit

let test_auto_bake () =
  register_test ~title:"auto bake" ~tags:["auto_bake"] @@ fun () ->
  let* node = start_sandbox ~block_time:1 ~auto_bake:true () in
  Log.info "Waiting for blocks to be baked without RPC calls" ;
  let* (_ : int) =
    Sc_rollup_node.wait_for_level ~timeout:60. node (initial_level + 3)
  in
  unit

let test_mock_l1_rpcs () =
  register_test
    ~title:"mock Layer 1 RPCs"
    ~tags:["mock_l1"; "client"]
    ~uses_client:true
  @@ fun () ->
  let* node = start_sandbox () in
  let client =
    Client.create
      ~endpoint:(Client.Foreign_endpoint (Sc_rollup_node.mock_l1_endpoint node))
      ()
  in
  let* header =
    Client.rpc
      GET
      ["chains"; "main"; "blocks"; "head"; "header"; "shell"]
      client
  in
  Check.(
    (JSON.(header |-> "level" |> as_int) = initial_level)
      int
      ~error_msg:"expected mock head level %R, got %L") ;
  let* chain_id = Client.rpc GET ["chains"; "main"; "chain_id"] client in
  Check.is_true
    ~__LOC__
    (JSON.as_string chain_id =~ rex "^Net")
    ~error_msg:"expected a chain id" ;
  unit

let register () =
  test_inject_and_bake () ;
  test_commitments () ;
  test_restart () ;
  test_auto_bake () ;
  test_mock_l1_rpcs ()
