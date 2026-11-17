(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs. <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)
(* Testing
   -------
   Component: Storage maintenance
   Invocation: dune exec tezt/tests/main.exe -- -f storage_maintenance.ml
   Subject: Tests the storage maintenance behaviour
*)

let team = Tag.layer1

let bake_blocks node client ~blocks_to_bake =
  Log.info "Baking a batch of %d blocks on %s" blocks_to_bake (Node.name node) ;
  repeat blocks_to_bake @@ fun () ->
  Client.bake_for_and_wait
    ~endpoint:(Node node)
    ~node
    ~minimal_timestamp:true
    client

let wait_for_context_gc node ~expected =
  Node.wait_for node "start_context_gc.v0" @@ fun _json ->
  if expected then Some ()
  else Test.fail "Unexpected start_context_gc event caught"

let wait_for_context_split node ~expected =
  let filter json =
    let level = JSON.(json |> as_int) in
    if expected then Some level
    else Test.fail "Unexpected start_context_split event caught"
  in

  Node.wait_for node "start_context_split.v0" filter

let test_context_pruning_call =
  Protocol.register_test
    ~__FILE__
    ~title:"storage context pruning call"
    ~tags:[team; "storage"; "maintenance"; "context"; "pruning"]
  @@ fun protocol ->
  let* node1, client =
    Client.init_with_protocol
      ~node_name:"no_gc"
      ~nodes_args:Node.[Synchronisation_threshold 0; Disable_context_pruning]
      `Client
      ~protocol
      ()
  in
  (* As the context pruning is enabled by default,we specify nothing
     on the command line. *)
  let* node2 =
    Node.init
      ~name:"with_gc"
      (* Disable the storage maintenance delay to have a deterministic
         behavior. *)
      Node.[Synchronisation_threshold 0; Storage_maintenance_delay "disabled"]
  in
  let* () = Client.Admin.connect_address ~peer:node2 client in
  let* (_ : int) = Node.wait_for_level node2 1 in
  let blocks_per_cycle = 8 in
  let blocks_to_bake = 2 * blocks_per_cycle in
  let (_wait_no_context_gc : unit Lwt.t) =
    wait_for_context_gc node1 ~expected:false
  in
  let (_wait_no_context_split : int Lwt.t) =
    wait_for_context_split node1 ~expected:false
  in
  let (wait_context_gc : unit Lwt.t) =
    wait_for_context_gc node2 ~expected:true
  in
  let (wait_context_split : int Lwt.t) =
    wait_for_context_split node2 ~expected:true
  in
  let* () = bake_blocks node1 client ~blocks_to_bake in
  let* () = wait_context_gc and* (_ : int) = wait_context_split in
  unit

let wait_for_complete_storage_maintenance node target =
  let filter json =
    let level = JSON.(json |> as_int) in
    if level = target then Some () else None
  in
  let wait_for_ending_merge () =
    Node.wait_for node "end_merging_stores.v0" @@ fun _json -> Some ()
  in
  let* () = Node.wait_for node "start_merging_stores.v0" filter in
  wait_for_ending_merge ()

let test_disabled_maintenance_delay =
  Protocol.register_test
    ~__FILE__
    ~title:"storage maintenance disabled delay"
    ~tags:[team; "storage"; "maintenance"; "delay"; "disabled"]
  @@ fun protocol ->
  let* node =
    Node.init
      Node.[Synchronisation_threshold 0; Storage_maintenance_delay "disabled"]
  in
  let* client = Client.init ~endpoint:(Node node) () in
  let* () = Client.activate_protocol_and_wait ~protocol ~node client in
  let blocks_per_cycle = 8 in
  let blocks_to_bake = 2 * blocks_per_cycle in
  let wait_merge =
    wait_for_complete_storage_maintenance node (blocks_per_cycle + 1)
  in
  let* () = bake_blocks node client ~blocks_to_bake in
  Log.info "Waiting for the merge" ;
  let* () = wait_merge in
  unit

(* This test aims to check the behavior of the custom delayed storage
   maintenance.  To do so, it will start 2 nodes, 1 with the delay set
   to 2 and 1 without any delay and check the following behavior:

                    regular_node           delayed_node
    (A) LEVEL 1 : --------------------------------------
         /\              |                       |
    blocks_per_cycle     |                       |
         \/              |                       |
    (B) LEVEL 9 :  (storage maint.)              |
         /\              |                       |
     custom_delay        |                       |
         \/              |                       |
        LEVEL 11 :       |           (delayed storage maint.)
         /\              |                       |
   (blocks_per_cycle     |                       |
          -              |                       |
     custom_delay)       |                       |
         \/              |                       |
    (C) LEVEL 17 : (storage maint.)          (restart)
         /\              |                       |
     custom_delay        |                       |
         \/              |                       |
        LEVEL 19 :       |           (delayed storage maint.)
         /\              |                       |
   (blocks_per_cycle     |                       |
          -              |                       |
     custom_delay)       |                       |
        LEVEL 25 : (storage maint.)   (restart + disable delay)
        LEVEL 26 :       |                 (storage maint.)
*)
let test_custom_maintenance_delay =
  Protocol.register_test
    ~__FILE__
    ~title:"storage maintenance custom delay"
    ~tags:[team; "storage"; "maintenance"; "delay"; "custom"]
  @@ fun protocol ->
  let custom_delay = 2 in
  let* delayed_node =
    Node.init
      ~name:"delayed_node"
      Node.
        [
          Synchronisation_threshold 0;
          Storage_maintenance_delay (string_of_int custom_delay);
        ]
  in
  let* regular_node =
    Node.init
      ~name:"regular_node"
      (* Disable the storage maintenance delay to have a deterministic
         behavior. *)
      Node.[Synchronisation_threshold 0; Storage_maintenance_delay "disabled"]
  in
  let* client = Client.init ~endpoint:(Node delayed_node) () in
  let* () = Client.Admin.connect_address ~peer:regular_node client in
  let* () =
    Client.activate_protocol_and_wait ~protocol ~node:delayed_node client
  in
  let* (_ : int) = Node.wait_for_level regular_node 1 in
  let blocks_per_cycle = 8 in
  (* Step A: We bake enough blocks to trigger the first storage
     maintenance. We expect the regular node to merge immediately and
     the delayed node to merge after the given delay. *)
  let merge_level_A = 1 in
  let wait_context_split_A =
    wait_for_context_split delayed_node ~expected:true
  in
  let wait_delayed_storage_maintenance_A =
    wait_for_complete_storage_maintenance delayed_node merge_level_A
  in
  let wait_regular_storage_maintenance_A =
    wait_for_complete_storage_maintenance regular_node merge_level_A
  in
  let* () =
    let nb = blocks_per_cycle in
    Log.info "Baking %d blocks to trigger the regular storage maintenance" nb ;
    bake_blocks delayed_node client ~blocks_to_bake:nb
  in
  Log.info "Waiting for the regular storage maintenance" ;
  let* () = wait_regular_storage_maintenance_A in
  (* We must ensure that the context split is not delayed. Indeed, for
     the sake of performance, the context split aims to be called on the
     block candidate to a future GC. See
     [Lib_context.Sigs.Context.split] for more details. *)
  Log.info "Waiting for the context split event" ;
  let* split_level_A = wait_context_split_A in
  Check.(
    (merge_level_A = split_level_A)
      int
      ~error_msg:"split level was expected on level %L but found on %R") ;
  let* () =
    let nb = custom_delay in
    Log.info "Baking %d blocks to trigger the delayed storage maintenance" nb ;
    bake_blocks delayed_node client ~blocks_to_bake:nb
  in
  Log.info "Waiting for the delayed storage maintenance" ;
  let* () = wait_delayed_storage_maintenance_A in
  (* Step B: We bake enough blocks to trigger the delayed maintenance
     but restart the node to check that the delay is maintained. *)
  let merge_level_B = merge_level_A + blocks_per_cycle in
  let wait_context_split_B =
    wait_for_context_split delayed_node ~expected:true
  in
  let wait_regular_storage_maintenance_B =
    wait_for_complete_storage_maintenance regular_node merge_level_B
  in
  let* () =
    let nb = blocks_per_cycle - custom_delay in
    Log.info "Baking %d blocks to trigger the regular storage maintenance" nb ;
    bake_blocks delayed_node client ~blocks_to_bake:nb
  in
  Log.info "Waiting for the context split event" ;
  let* split_level_B = wait_context_split_B in
  Check.(
    (merge_level_B = split_level_B)
      int
      ~error_msg:"split level was expected on level %L but found on %R") ;
  let* () = wait_regular_storage_maintenance_B in
  Log.info "Restarting delayed storage maintenance node" ;
  let* () = Node.terminate delayed_node in
  let* () = Node.run delayed_node [] in
  let* () = Node.wait_for_ready delayed_node in
  let* () =
    let nb = 1 in
    Log.info
      "Baking %d blocks should not trigger delayed storage maintenance"
      nb ;
    bake_blocks delayed_node client ~blocks_to_bake:nb
  in
  let wait_delayed_storage_maintenance_B =
    wait_for_complete_storage_maintenance delayed_node merge_level_B
  in
  let* () =
    let nb = 1 in
    Log.info "Baking %d blocks should trigger delayed storage maintenance" nb ;
    bake_blocks delayed_node client ~blocks_to_bake:nb
  in
  let* () = wait_delayed_storage_maintenance_B in
  let merge_level_C = merge_level_B + blocks_per_cycle in
  let* () =
    let nb = blocks_per_cycle - custom_delay in
    Log.info "Baking %d blocks to trigger the delayed storage maintenance" nb ;
    bake_blocks delayed_node client ~blocks_to_bake:nb
  in
  Log.info "Restarting node and disable storage maintenance delay" ;
  let* () = Node.terminate delayed_node in
  let* () = Node.run delayed_node [Storage_maintenance_delay "disabled"] in
  let* () = Node.wait_for_ready delayed_node in
  let wait_delayed_storage_maintenance_C =
    wait_for_complete_storage_maintenance delayed_node merge_level_C
  in
  let* () =
    let nb = 1 in
    Log.info
      "Baking %d blocks should reset delayed storage maintenance and trigger \
       the merge"
      nb ;
    bake_blocks delayed_node client ~blocks_to_bake:nb
  in
  let* () = wait_delayed_storage_maintenance_C in
  unit

(* The exclusion and limit are computed according to the
   `Lib_shell_services.Storage_maintenance.default_auto_delay`
   function. *)
let check_auto_delay_value ~blocks_per_cycle ~target ~level =
  let exclusion = max 1 (blocks_per_cycle / 20) in
  let limit = blocks_per_cycle / 2 in
  let generated_delay = target - level in
  Check.(
    (generated_delay >= exclusion)
      int
      ~error_msg:"delay is %L but is expected to be above %R") ;
  Check.(
    (generated_delay <= limit)
      int
      ~error_msg:"delay is %L but is expected to be below %R") ;
  unit

let wait_for_auto_delayed_maintenance node =
  let filter json =
    let mode = JSON.(json |-> "mode" |> as_string) in
    let target = JSON.(json |-> "level" |> as_int) in
    if mode = "auto" then Some target else None
  in
  Node.wait_for node "start_delayed_maintenance.v0" filter

let get_blocks_per_cycle client =
  let* constants =
    Client.RPC.call client @@ RPC.get_chain_block_context_constants ()
  in
  let blocks_per_cycle = JSON.(constants |-> "blocks_per_cycle" |> as_int) in
  return blocks_per_cycle

(* This test aims to check the behaviour of the auto mode of the
   storage maintenance. As this "auto" parameter introduces
   randomness, the test will run several steps to, hopefully, have
   various delayed values.
   A step consist in:
   - bake several blocks to trigger a delayed maintenance,
   - check that the delay respects the constraints,
   - bake several blocks to actually merge.
*)
let test_auto_maintenance_delay =
  Protocol.register_test
    ~__FILE__
    ~title:"storage maintenance auto delay"
    ~tags:[team; "storage"; "maintenance"; "delay"; "auto"]
  @@ fun protocol ->
  let* delayed_node =
    Node.init
      ~name:"delayed_node"
      ~event_sections_levels:[("node.store", `Info)]
      (* No need to set the storage maintenance flag, it is expected
         to be set to "auto", by default, by the node. *)
      Node.[Synchronisation_threshold 0]
  in
  let* client = Client.init ~endpoint:(Node delayed_node) () in
  let* () =
    Client.activate_protocol_and_wait ~protocol ~node:delayed_node client
  in
  let* blocks_per_cycle = get_blocks_per_cycle client in
  let step cpt ~next_cycle_dist =
    Log.info "Starting step %d" cpt ;
    let wait_context_split =
      wait_for_context_split delayed_node ~expected:true
    in
    let wait_delayed_maintenance =
      wait_for_auto_delayed_maintenance delayed_node
    in
    Log.info "Bake %d blocks to trigger a store merge" next_cycle_dist ;
    let* () = bake_blocks delayed_node client ~blocks_to_bake:next_cycle_dist in
    Log.info "Wait for the maintenance delay event" ;
    let* next_target = wait_delayed_maintenance in
    let merge_target_level = (cpt * blocks_per_cycle) + 1 in
    let merge_trigger_level = ((cpt + 1) * blocks_per_cycle) + 1 in
    (* We must ensure that the context split is not delayed. Indeed, for
       the sake of performance, the context split aims to be called on the
       block candidate to a future GC. See
       [Lib_context.Sigs.Context.split] for more details. *)
    Log.info "Waiting for the context split event" ;
    let* split_level = wait_context_split in
    Check.(
      (merge_target_level = split_level)
        int
        ~error_msg:"split level was expected on level %L but found on %R") ;
    let* () =
      check_auto_delay_value
        ~blocks_per_cycle
        ~target:next_target
        ~level:merge_trigger_level
    in
    let* current_level = Node.get_level delayed_node in
    let just_before_delayed_trigger_level = next_target - current_level - 1 in
    Log.info
      "Bake enough blocks (%d) to be 1 block before the trigger of the delayed \
       maintenance"
      just_before_delayed_trigger_level ;
    let* () =
      bake_blocks
        delayed_node
        client
        ~blocks_to_bake:just_before_delayed_trigger_level
    in
    let wait_merge =
      wait_for_complete_storage_maintenance delayed_node merge_target_level
    in
    Log.info "Bake 1 block to trigger the actual delayed maintenance" ;
    let* () = bake_blocks delayed_node client ~blocks_to_bake:1 in
    let* () = wait_merge in
    let to_next_cycle =
      blocks_per_cycle - just_before_delayed_trigger_level - 1
    in
    Log.info "Step %d finished" cpt ;
    return to_next_cycle
  in
  let run_steps nb =
    let rec loop cpt acc =
      if cpt >= nb then unit
      else
        let* acc = step cpt ~next_cycle_dist:acc in
        loop (cpt + 1) acc
    in
    loop 0 8
  in
  (* Run several steps to get various "auto" (random) delays. *)
  run_steps 3

(* OCaml 5 forbids [Unix.fork] in a process once it has spawned a domain.
   [node_with_domains ~mode ~before_activation protocol] starts a node
   ([node]) that receives its blocks and consensus operations from a
   multi-process node ([baker_node]) running the baker. [node] runs in
   single-process mode if [mode] is [`Singleprocess], and with an external
   validator otherwise. [node] classifies the operations in its mempool with
   batches of at least two sub-batches, so that the mempool's task workers
   spawn domains in the node process, whatever [mode] is.

   [before_activation] is called with a client of [baker_node] before the
   protocol is activated, i.e. before any domain is spawned by the mempool of
   [baker_node]; its result is returned with [node] and its client.

   In single-process mode, [node] owns the read-write context: the function
   then also waits for [expected_gcs] successful context GCs on [node], and
   checks that domains were spawned before the first one, as otherwise a GC
   relying on [Unix.fork] would succeed and the test would not detect it. With
   an external validator, the context GC runs in the validator process, whose
   events are not visible to Tezt: the function only waits for [node] to spawn
   domains. *)
let node_with_domains ~mode ~before_activation protocol =
  let expected_gcs = 2 in
  (* Same as [Tezos_bees.Task_worker.number_of_domains] in [node]. *)
  let number_of_domains =
    max (min (Domain.recommended_domain_count () / 2) 8) 1
  in
  let* baker_node =
    Node.init
      ~name:"baker_node"
      Node.[Synchronisation_threshold 0; Storage_maintenance_delay "disabled"]
  in
  let mode_arguments, name =
    match mode with
    | `Singleprocess -> (Node.[Singleprocess], "singleprocess_node")
    | `External_validator -> ([], "external_validator_node")
  in
  let* node =
    Node.init
      ~name
      ~patch_config:
        (Node.Config_file.set_prevalidator
           ~operations_batch_size:(2 * number_of_domains))
      (mode_arguments
      @ Node.
          [
            Synchronisation_threshold 0;
            Storage_maintenance_delay "disabled";
            Peer (Node.point_str baker_node);
          ])
  in
  let domains_spawned =
    Node.wait_for node "bees_started_task.v0" (fun _ -> Some ())
  in
  let domains_spawned_for =
    Node.wait_for node "bees_started_for_task.v0" (fun _ -> Some ())
  in
  let domains_spawned = Lwt.pick [domains_spawned; domains_spawned_for] in
  let gc_failed =
    let fail name =
      Node.wait_for node name @@ fun json ->
      Some (Format.sprintf "%s: %s" name (JSON.encode json))
    in
    Lwt.pick
      [fail "merge_error.v0"; fail "gc_failure.v0"; fail "gc_launch_failure.v0"]
  in
  let first_gc_started =
    Node.wait_for node "starting_gc.v0" (fun _ -> Some ())
  in
  let gcs = ref 0 in
  let gcs_done =
    Node.wait_for node "ending_gc.v0" @@ fun _json ->
    incr gcs ;
    if !gcs >= expected_gcs then Some () else None
  in
  let* client = Client.init ~endpoint:(Node node) () in
  let* baker_client = Client.init ~endpoint:(Node baker_node) () in
  let* result = before_activation baker_client in
  let* parameter_file =
    Protocol.write_parameter_file
      ~base:(Right (protocol, None))
      [(["blocks_per_cycle"], `Int 4); (["nonce_revelation_threshold"], `Int 2)]
  in
  let* () =
    Client.activate_protocol_and_wait
      ~timestamp:Now
      ~parameter_file
      ~protocol
      ~node:baker_node
      baker_client
  in
  let delegates =
    Array.to_list
    @@ Array.map (fun key -> Account.(key.alias)) Account.Bootstrap.keys
  in
  let* _baker = Agnostic_baker.init ~delegates baker_node baker_client in
  (* [Lwt.choose] rather than [Lwt.pick] below, as the latter would cancel
     [fail_on_gc_failure], which is used twice. *)
  let fail_on_gc_failure =
    let* error = gc_failed in
    Test.fail "Storage maintenance failed in single-process mode: %s" error
  in
  Log.info "Waiting for the mempool of %s to spawn domains" (Node.name node) ;
  let* () =
    match mode with
    | `External_validator -> domains_spawned
    | `Singleprocess ->
        Lwt.choose
          [
            domains_spawned;
            (let* () = first_gc_started in
             Test.fail
               "A context GC started before %s spawned any domain: the test \
                cannot detect a GC relying on Unix.fork"
               (Node.name node));
            fail_on_gc_failure;
          ]
  in
  let* () =
    match mode with
    | `External_validator -> unit
    | `Singleprocess ->
        Log.info "Waiting for %d successful context GCs" expected_gcs ;
        Lwt.choose [gcs_done; fail_on_gc_failure]
  in
  return (node, client, result)

(* Regression test: the context GC triggered by the storage maintenance of a
   single-process node must not rely on [Unix.fork], and neither must the
   [/stats/memory] RPC. *)
let test_singleprocess_maintenance =
  Protocol.register_test
    ~__FILE__
    ~title:"storage maintenance in single-process mode"
    ~tags:[team; "storage"; "maintenance"; "singleprocess"]
    ~uses:(fun _protocol -> [Constant.octez_agnostic_baker])
  @@ fun protocol ->
  let* node, _client, () =
    node_with_domains
      ~mode:`Singleprocess
      ~before_activation:(fun _ -> unit)
      protocol
  in
  Log.info "Check that the memory stats RPC does not rely on Unix.fork" ;
  let* (_ : JSON.t) = Node.RPC.call node RPC.get_stats_memory in
  unit

(* Regression test: compiling a protocol must not rely on [Unix.fork]. A
   single-process node is used, as it is guaranteed to have spawned domains
   once its context GC ran. *)
let test_singleprocess_protocol_injection =
  Protocol.register_test
    ~__FILE__
    ~title:"protocol injection in single-process mode after a context GC"
    ~tags:
      [
        team;
        "storage";
        "maintenance";
        "singleprocess";
        "injection";
        "not_static";
      ]
    ~uses:(fun _protocol -> [Constant.octez_agnostic_baker])
  @@ fun protocol ->
  let* node, client, () =
    node_with_domains
      ~mode:`Singleprocess
      ~before_activation:(fun _ -> unit)
      protocol
  in
  let protocol_path = "src/bin_client/test/proto_test_injection" in
  Log.info "Inject protocol %s in %s" protocol_path (Node.name node) ;
  let* protocol_hash = Client.Admin.inject_protocol ~protocol_path client in
  let* protocols = Client.Admin.list_protocols client in
  Check.list_mem
    Check.string
    ~__LOC__
    protocol_hash
    protocols
    ~error_msg:"Expected the injected protocol %L to be in the node's list %R" ;
  unit

(* Regression test: compiling a protocol fetched from a peer must not rely on
   [Unix.fork], whether the node runs in single-process mode or with an
   external validator: in both cases, the protocol is compiled in the node
   process, which spawned domains. The protocol is injected in [baker_node]
   only, before it spawns any domain, and fetched by the node under test
   through the [/fetch_protocol] RPC. *)
let test_protocol_fetch ~mode =
  let mode_tag, mode_name =
    match mode with
    | `Singleprocess -> ("singleprocess", "single-process mode")
    | `External_validator -> ("external_validator", "external validator mode")
  in
  Protocol.register_test
    ~__FILE__
    ~title:
      (sf "protocol fetched from a peer in %s after spawning domains" mode_name)
    ~tags:[team; "protocol"; "fetch"; "domains"; mode_tag; "not_static"]
    ~uses:(fun _protocol ->
      [Constant.octez_agnostic_baker; Constant.octez_protocol_compiler])
  @@ fun protocol ->
  let protocol_path = "src/bin_client/test/proto_test_injection" in
  let* node, client, protocol_hash =
    node_with_domains
      ~mode
      ~before_activation:(fun baker_client ->
        Log.info "Inject protocol %s in baker_node" protocol_path ;
        Client.Admin.inject_protocol ~protocol_path baker_client)
      protocol
  in
  let* protocols = Client.Admin.list_protocols client in
  Check.(
    (List.mem protocol_hash protocols = false)
      bool
      ~__LOC__
      ~error_msg:
        "Expected the protocol to be unknown to the node before fetching it") ;
  let fetching =
    Node.wait_for node "fetching_protocol.v0" @@ fun json ->
    if JSON.(json |-> "hash" |> as_string) = protocol_hash then Some ()
    else None
  in
  let failure =
    let fail name =
      Node.wait_for node name @@ fun json ->
      Some (Format.sprintf "%s: %s" name (JSON.encode json))
    in
    (* A compilation raising an exception (e.g. [Unix.fork] being refused)
       makes the protocol validator worker fail, which is reported by the
       generic [lwt-worker_failed] event of [Lwt_utils.worker] rather than by
       an event of its own. This event is not a simple event: Tezt names it
       after its only field, [error], whose value is the exception. *)
    let worker_failed, worker_failed_resolver = Lwt.wait () in
    Node.on_event node (fun {name; value; _} ->
        match JSON.unannotate value with
        | `String error when name = "error" && Lwt.is_sleeping worker_failed ->
            Lwt.wakeup_later
              worker_failed_resolver
              (Format.sprintf "lwt-worker_failed: %s" error)
        | _ -> ()) ;
    let* error =
      Lwt.pick
        [
          worker_failed;
          fail "cannot_run_compiler.v0";
          fail "compilation_error.v0";
          fail "compilation_interrupted.v0";
          fail "unexpected_worker_error.v0";
        ]
    in
    Test.fail "Compiling the fetched protocol failed: %s" error
  in
  let timeout =
    let* () = Lwt_unix.sleep 120. in
    Test.fail "Timeout while fetching protocol %s" protocol_hash
  in
  Log.info
    "Fetch protocol %s from baker_node in %s"
    protocol_hash
    (Node.name node) ;
  (* [Lwt.choose] rather than [Lwt.pick], as the latter would cancel
     [timeout], which is used twice. *)
  let* (_ : JSON.t) =
    Lwt.choose
      [
        Node.RPC.call node (RPC.get_fetch_protocol protocol_hash);
        failure;
        timeout;
      ]
  in
  let* () = Lwt.choose [fetching; timeout] in
  let* protocols = Client.Admin.list_protocols client in
  Check.list_mem
    Check.string
    ~__LOC__
    protocol_hash
    protocols
    ~error_msg:"Expected the fetched protocol %L to be in the node's list %R" ;
  unit

let register ~protocols =
  test_context_pruning_call protocols ;
  test_disabled_maintenance_delay protocols ;
  test_custom_maintenance_delay protocols ;
  test_auto_maintenance_delay protocols ;
  test_singleprocess_maintenance protocols ;
  test_singleprocess_protocol_injection protocols ;
  test_protocol_fetch ~mode:`Singleprocess protocols ;
  test_protocol_fetch ~mode:`External_validator protocols
