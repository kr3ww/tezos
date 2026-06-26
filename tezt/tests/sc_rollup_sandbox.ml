(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Smart rollup node (sandbox mode)
   Invocation:   dune exec tezt/tests/main.exe -- --file sc_rollup_sandbox.ml
   Subject:      Test the Layer-1-less sandbox mode of the smart rollup node:
                 it builds its inbox from messages injected through RPC and
                 forges blocks on demand, with no Layer 1 node. *)

(* A valid (but arbitrary) smart rollup address; in sandbox mode it is only an
   identifier, there is no Layer 1 to originate it on. *)
let rollup_address = "sr163Lv22CdE8QagCwf48PWDTquk6isQwv57"

(* "Hello" as a hex-encoded external message payload. *)
let hello_message = "48656c6c6f"

let inject_messages node messages =
  Sc_rollup_node.RPC.call node
  @@ Sc_rollup_rpc.post_sandbox_inbox_injection messages

let forge_block ?timestamp node =
  Lwt.map fst
  @@ Sc_rollup_node.RPC.call node
  @@ Sc_rollup_rpc.post_sandbox_block_forge ?timestamp ()

(* Like [forge_block] but also returns the number of messages included in the
   forged block. *)
let forge_block_with_count ?timestamp node =
  Sc_rollup_node.RPC.call node
  @@ Sc_rollup_rpc.post_sandbox_block_forge ?timestamp ()

(* Inject messages through the standard batcher RPC (the same path a client
   uses), rather than the sandbox-specific injection RPC. *)
let batcher_inject node messages =
  Sc_rollup_node.RPC.call node
  @@ Sc_rollup_rpc.post_local_batcher_injection ~messages ()

let tezos_level node =
  Sc_rollup_node.RPC.call node
  @@ RPC_core.make GET ["global"; "tezos_level"] JSON.as_int

let test_sandbox_forge () =
  Test.register
    ~__FILE__
    ~title:"Smart rollup sandbox: inject and forge"
    ~tags:["smart_rollup"; "sandbox"; "rollup_node"]
    ~uses:[Constant.octez_smart_rollup_node]
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
  @@ fun () ->
  let kind = "arith" in
  let boot_sector_file = Temp.file "boot_sector" in
  write_file boot_sector_file ~contents:"0" ;
  let node = Sc_rollup_node.create_sandbox ~kind () in
  let* () =
    Sc_rollup_node.run_sandbox
      ~pvm_kind:kind
      ~boot_sector_file
      node
      rollup_address
      []
  in
  Log.info "Sandbox node ready, checking genesis level" ;
  let* level = tezos_level node in
  Check.((level = 0) int ~error_msg:"expected genesis level %R, got %L") ;
  Log.info "Injecting one message" ;
  let* pending = inject_messages node [hello_message] in
  Check.((pending = 1) int ~error_msg:"expected %R pending message, got %L") ;
  Log.info "Forging first block" ;
  let* forged_level = forge_block node in
  Check.((forged_level = 1) int ~error_msg:"expected forged level %R, got %L") ;
  Log.info "Fetching the forged block's messages through the standard RPC" ;
  let* block =
    Sc_rollup_node.RPC.call node
    @@ Sc_rollup_rpc.get_global_block ~block:(string_of_int forged_level) ()
  in
  Check.(
    (block.Sc_rollup_rpc.level = forged_level)
      int
      ~error_msg:"expected block level %R, got %L") ;
  (* Besides the injected external message, every inbox level carries 3
     protocol-inserted messages (start-of-level, info-per-level,
     end-of-level). *)
  let nb_protocol_messages = 3 in
  Check.(
    (List.length block.Sc_rollup_rpc.messages = 1 + nb_protocol_messages)
      int
      ~error_msg:"expected %R messages in forged block, got %L") ;
  (* Messages are hex-encoded; the injected payload appears verbatim within its
     serialized external message. *)
  Check.is_true
    ~__LOC__
    (List.exists (fun m -> m =~ rex hello_message) block.Sc_rollup_rpc.messages)
    ~error_msg:"injected message not found in forged block's messages" ;
  Log.info "Forging an empty second block" ;
  let* forged_level = forge_block node in
  Check.((forged_level = 2) int ~error_msg:"expected forged level %R, got %L") ;
  let* level = tezos_level node in
  Check.((level = 2) int ~error_msg:"expected level %R after forging, got %L") ;
  unit

let test_sandbox_resume () =
  Test.register
    ~__FILE__
    ~title:"Smart rollup sandbox: resume existing data directory"
    ~tags:["smart_rollup"; "sandbox"; "rollup_node"; "resume"]
    ~uses:[Constant.octez_smart_rollup_node]
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
  @@ fun () ->
  let kind = "arith" in
  let boot_sector_file = Temp.file "boot_sector" in
  write_file boot_sector_file ~contents:"0" ;
  let node = Sc_rollup_node.create_sandbox ~kind () in
  let* () =
    Sc_rollup_node.run_sandbox
      ~pvm_kind:kind
      ~boot_sector_file
      node
      rollup_address
      []
  in
  let* (_ : int) = forge_block node in
  let* level = forge_block node in
  Check.((level = 2) int ~error_msg:"expected level %R before restart, got %L") ;
  Log.info "Restarting the node on the same data directory" ;
  let* () = Sc_rollup_node.terminate node in
  let* () =
    Sc_rollup_node.run_sandbox
      ~pvm_kind:kind
      ~boot_sector_file
      node
      rollup_address
      []
  in
  let* level = tezos_level node in
  Check.((level = 2) int ~error_msg:"expected resumed level %R, got %L") ;
  Log.info "Forging after resume" ;
  let* forged_level = forge_block node in
  Check.((forged_level = 3) int ~error_msg:"expected forged level %R, got %L") ;
  unit

let test_sandbox_batcher () =
  Test.register
    ~__FILE__
    ~title:"Smart rollup sandbox: inject through the batcher and forge"
    ~tags:["smart_rollup"; "sandbox"; "rollup_node"; "batcher"]
    ~uses:[Constant.octez_smart_rollup_node]
    ~uses_node:false
    ~uses_client:false
    ~uses_admin_client:false
  @@ fun () ->
  let kind = "arith" in
  let boot_sector_file = Temp.file "boot_sector" in
  write_file boot_sector_file ~contents:"0" ;
  let node = Sc_rollup_node.create_sandbox ~kind () in
  let* () =
    Sc_rollup_node.run_sandbox
      ~pvm_kind:kind
      ~boot_sector_file
      node
      rollup_address
      []
  in
  Log.info "Injecting two messages through the batcher" ;
  let* (_ids : string list) = batcher_inject node ["Hello"; "World"] in
  Log.info "Messages should sit in the batcher queue until the next forge" ;
  let* queue =
    Sc_rollup_node.RPC.call node @@ Sc_rollup_rpc.get_local_batcher_queue ()
  in
  Check.(
    (List.length queue = 2)
      int
      ~error_msg:"expected %R messages in the batcher queue, got %L") ;
  Log.info "Forging a block flushes the batcher into the inbox" ;
  let* forged_level, num_messages = forge_block_with_count node in
  Check.((forged_level = 1) int ~error_msg:"expected forged level %R, got %L") ;
  Check.(
    (num_messages = 2)
      int
      ~error_msg:"expected %R messages in the forged block, got %L") ;
  Log.info "Batcher queue should now be empty" ;
  let* queue =
    Sc_rollup_node.RPC.call node @@ Sc_rollup_rpc.get_local_batcher_queue ()
  in
  Check.(
    (List.length queue = 0)
      int
      ~error_msg:"expected an empty batcher queue, got %L messages") ;
  unit

let register () =
  test_sandbox_forge () ;
  test_sandbox_resume () ;
  test_sandbox_batcher ()
