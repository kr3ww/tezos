(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Smart rollup node, WASM PVM dual state (Irmin + NDS)
   Invocation:   dune exec tezt/tests/main.exe -- --file sc_rollup_nds.ml
   Subject:      A rollup whose kernel writes the same keys to the Irmin
                 durable storage and to the NDS. The rollup is bootstrapped at
                 the canonical address, so its own outbox message activates
                 NDS on chain. The rollup node then changes to the dual
                 context backend.
*)

open Sc_rollup_helpers

let kind = "wasm_2_0_0"

(* The bootstrap address is also the canonical rollup address. *)
let rollup_address = "sr163Lv22CdE8QagCwf48PWDTquk6isQwv57"

let nds_signal = "nds_host_functions"

(* Commands of the [nds_dual_write] kernel: a word, then the key, then the
   value, separated by spaces.  See [src/kernel_nds_dual_write]. *)
module Cmd = struct
  let signal = "signal"

  let activate = "activate"

  let nds_hash = "nds-hash"

  let write key value = sf "write %s %s" key value

  let nds_write key value = sf "write-nds %s %s" key value

  let irmin_write key value = sf "write-irmin %s %s" key value

  let check key = "check " ^ key

  let delete key = "delete " ^ key
end

(* Outcome keys the kernel writes in the Irmin durable storage. *)
let result_key = "/dual/result"

let error_key = "/dual/error"

let nds_db_hash_key = "/dual/nds_db_hash"

let sentinel_key = "/kernel/env/activate_nds"

(* Short periods: the tests wait for cementation several times. *)
let commitment_period = 2

let challenge_window = 5

(* -------------------------------------------------------------------- *)
(* Driving the rollup                                                   *)
(* -------------------------------------------------------------------- *)

(** Send [commands] as external messages in one block and wait for the
    rollup node to process it.  Returns the inbox level of the commands. *)
let send_commands ?(src = Constant.bootstrap2.alias) client rollup_node commands
    =
  let* () =
    send_text_messages
      ~input_format:`Hex
      ~src
      client
      (List.map hex_encode commands)
  in
  let* level = Client.level client in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level in
  return level

let durable_value ?block rollup_node key =
  let* value =
    Sc_rollup_node.RPC.call rollup_node
    @@ Sc_rollup_rpc.get_global_block_durable_state_value
         ?block
         ~pvm_kind:kind
         ~operation:Sc_rollup_rpc.Value
         ~key
         ()
  in
  return (Option.map (fun hex -> Hex.to_string (`Hex hex)) value)

(** Check that the kernel recorded [result] (and [error], absent by
    default) for its last command. *)
let check_outcome ~__LOC__ ?expected_error rollup_node expected_result =
  let* got = durable_value rollup_node result_key in
  Check.(
    (got = Some expected_result)
      (option string)
      ~__LOC__
      ~error_msg:"The kernel recorded result %L, expected %R") ;
  let* got = durable_value rollup_node error_key in
  Check.(
    (got = expected_error)
      (option string)
      ~__LOC__
      ~error_msg:"The kernel recorded error %L, expected %R") ;
  unit

let check_durable ~__LOC__ ?block rollup_node key expected =
  let* got = durable_value ?block rollup_node key in
  Check.(
    (got = expected)
      (option string)
      ~__LOC__
      ~error_msg:("Durable value at " ^ key ^ " is %L, expected %R")) ;
  unit

(** The [/pvm/nds_hash] marker, the only trace of the NDS in the state hash.
    It sits next to the durable storage, not inside it. *)
let nds_hash_marker ?block rollup_node =
  let* response =
    Sc_rollup_node.RPC.call_raw rollup_node
    @@ Sc_rollup_rpc.get_global_block_state ?block ~key:"pvm/nds_hash" ()
  in
  if response.RPC_core.code = 200 then
    Lwt.return_some
      (Hex.to_string
         (`Hex (JSON.as_string (JSON.parse ~origin:"nds_hash" response.body))))
  else Lwt.return_none

let check_marker ~__LOC__ ?block rollup_node expected =
  let* marker = nds_hash_marker ?block rollup_node in
  Check.(
    (Option.is_some marker = expected)
      bool
      ~__LOC__
      ~error_msg:"The /pvm/nds_hash marker is present: %L, expected %R") ;
  return marker

let state_hash ?block rollup_node =
  Sc_rollup_node.RPC.call rollup_node
  @@ Sc_rollup_rpc.get_global_block_state_hash ?block ()

(** The signals that Layer 1 recorded, each with its level. *)
let l1_signals node =
  let* json =
    Node.RPC.call_raw node
    @@ RPC.get_chain_block_context_raw_json ~path:["smart_rollup"; "signals"] ()
  in
  if json.RPC_core.code <> 200 then return []
  else
    JSON.parse ~origin:"signals" json.body
    |> JSON.as_list
    |> List.map (fun signal ->
           JSON.(signal |=> 0 |> as_string, signal |=> 1 |> as_int))
    |> return

(** Bake until [cond] holds, and let [rollup_node] process each block. Fail
    after [remaining] blocks. *)
let rec bake_until ~__LOC__ ~remaining ~what cond client rollup_node =
  let* stop = cond () in
  if stop then unit
  else if remaining = 0 then Test.fail ~__LOC__ "Gave up baking while %s" what
  else
    let* () = Client.bake_for_and_wait client in
    let* level = Client.level client in
    let* _ = Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level in
    bake_until ~__LOC__ ~remaining:(remaining - 1) ~what cond client rollup_node

(** Wait until Layer 1 cements the commitment for [outbox_level]. Then
    execute the first outbox message of that level on Layer 1, in the block
    at [execute_at] if given, and check that Layer 1 consumed it. Returns the
    level of the block that executed it. *)
let cement_and_execute_outbox ?execute_at ~challenge_window ~outbox_level client
    rollup_node =
  let* () =
    bake_until
      ~__LOC__
      ~remaining:((2 * (commitment_period + challenge_window)) + 4)
      ~what:
        "waiting for the commitment covering the outbox message to be cemented"
      (fun () ->
        let* _hash, lcc_level =
          last_cemented_commitment_hash_with_level
            ~sc_rollup:rollup_address
            client
        in
        return (lcc_level >= outbox_level))
      client
      rollup_node
  in
  let* () =
    match execute_at with
    | None -> unit
    | Some execute_at ->
        let* level = Client.level client in
        if level >= execute_at then
          Test.fail
            ~__LOC__
            "Level %d is already past the requested execution level %d"
            level
            execute_at ;
        bake_until
          ~__LOC__
          ~remaining:(execute_at - level)
          ~what:"reaching the block before the outbox execution"
          (fun () ->
            let* level = Client.level client in
            return (level = execute_at - 1))
          client
          rollup_node
  in
  let* proof =
    Sc_rollup_node.RPC.call rollup_node
    @@ Sc_rollup_rpc.outbox_proof_simple ~outbox_level ~message_index:0 ()
  in
  let {Sc_rollup_rpc.commitment_hash; proof} =
    match proof with
    | Some proof -> proof
    | None ->
        Test.fail
          ~__LOC__
          "The rollup node has no outbox proof for level %d"
          outbox_level
  in
  let*! () =
    Client.Sc_rollup.execute_outbox_message
      ~burn_cap:(Tez.of_int 10)
      ~rollup:rollup_address
      ~src:Constant.bootstrap3.alias
      ~commitment_hash
      ~proof
      client
  in
  let* () = Client.bake_for_and_wait client in
  let* level = Client.level client in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level in
  let* consumed =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_smart_rollups_smart_rollup_consumed_outputs
         ~sc_rollup:rollup_address
         ~outbox_level
         ()
  in
  Check.(
    (consumed = [0])
      (list int)
      ~__LOC__
      ~error_msg:
        "Layer 1 consumed the outputs %L at the outbox level, expected %R") ;
  return level

(** Make the kernel emit the canonical-rollup signal, execute it on Layer 1
    (see {!cement_and_execute_outbox}), and check that Layer 1 recorded it.
    Returns the level of the signal on Layer 1: NDS is activated on chain
    strictly above it. *)
let enable_nds_signal ?execute_at ?src ~challenge_window node client rollup_node
    =
  let* signal_level = send_commands ?src client rollup_node [Cmd.signal] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* activation_level =
    cement_and_execute_outbox
      ?execute_at
      ~challenge_window
      ~outbox_level:signal_level
      client
      rollup_node
  in
  let* signals = l1_signals node in
  Check.(
    (List.assoc_opt nds_signal signals = Some activation_level)
      (option int)
      ~__LOC__
      ~error_msg:"Layer 1 recorded the NDS signal at %L, expected %R") ;
  Log.info "Layer 1 enabled %s at level %d" nds_signal activation_level ;
  return activation_level

let check_nds_store ?(exists = true) ~__LOC__ rollup_node =
  let nds_dir =
    Filename.concat
      (Filename.concat (Sc_rollup_node.data_dir rollup_node) "context")
      "nds"
  in
  Check.(
    (Sys.file_exists nds_dir = exists)
      bool
      ~__LOC__
      ~error_msg:"The NDS store exists: %L, expected %R") ;
  unit

(** Bake the first block above the activation level. Every node in [nodes]
    stops because that block needs the dual backend, and restarts on the
    dual backend. *)
let restart_across_activation client ~args nodes =
  let stopped =
    List.map
      (Sc_rollup_node.check_error
         ~msg:(rex "Restart the node to evaluate block"))
      nodes
  in
  let* () = Client.bake_for_and_wait client in
  let* () = Lwt.join stopped in
  let* level = Client.level client in
  Lwt_list.iter_s
    (fun rollup_node ->
      Log.info
        "Rollup node %s stopped to switch backend, restarting it"
        (Sc_rollup_node.name rollup_node) ;
      (* [restart] lets tezt reap the exited process before relaunching. *)
      let* () =
        Sc_rollup_node.run ~restart:true rollup_node rollup_address args
      in
      let* _ = Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level in
      check_nds_store ~__LOC__ rollup_node)
    nodes

(* -------------------------------------------------------------------- *)
(* Scenarios                                                            *)
(* -------------------------------------------------------------------- *)

type setup = {
  client : Client.t;
  node : Node.t;
  rollup_node : Sc_rollup_node.t;
  args : Sc_rollup_node.argument list;
  preimages_dir : string;
  challenge_window : int;
}

(** Bootstrap the dual-write kernel at the canonical address and run an
    operator node on it. *)
let setup ?(challenge_window = challenge_window) ?timeout protocol =
  let* {
         bootstrap_smart_rollup;
         smart_rollup_node_data_dir;
         smart_rollup_node_extra_args;
       } =
    setup_bootstrap_smart_rollup
      ~name:"nds_dual_write"
      ~address:rollup_address
      ~installee:Constant.WASM.nds_dual_write_kernel
      ()
  in
  let* node, client =
    setup_l1
      ~bootstrap_smart_rollups:[bootstrap_smart_rollup]
      ~canonical_rollup_address:rollup_address
      ~commitment_period
      ~challenge_window
      ?timeout
      protocol
  in
  let rollup_node =
    Sc_rollup_node.create
      Operator
      node
      ~data_dir:smart_rollup_node_data_dir
      ~base_dir:(Client.base_dir client)
      ~kind
      ~default_operator:Constant.bootstrap1.alias
  in
  let args = smart_rollup_node_extra_args in
  (* The rollup node reads the protocol of the predecessor of the head, which
     must not be genesis. *)
  let* () = Client.bake_for_and_wait client in
  let* () = Sc_rollup_node.run rollup_node rollup_address args in
  let* _ = Sc_rollup_node.wait_sync ~timeout:300. rollup_node in
  let preimages_dir = Filename.concat smart_rollup_node_data_dir kind in
  return {client; node; rollup_node; args; preimages_dir; challenge_window}

(** Activate NDS on chain through the kernel, and check the activation
    semantics. The kernel writes the sentinel while NDS is not activated on
    chain. The sentinel has no effect until Layer 1 records the signal. The
    NDS then starts at the first kernel run above the recorded level, without
    another kernel action. A second write of the sentinel changes nothing.

    The node crosses the activation level while it runs ([`Running_node]: it
    stops and restarts), or at a restart with its head at that level
    ([`Restart_at_activation_level]: it opens the dual backend directly).
    Returns the level of the signal on Layer 1. *)
let activate_nds ?(crossing = `Running_node) ?src
    {node; client; rollup_node; args; challenge_window; _} =
  let* _ = check_marker ~__LOC__ rollup_node false in
  let* signals = l1_signals node in
  Check.(
    (List.assoc_opt nds_signal signals = None)
      (option int)
      ~__LOC__
      ~error_msg:"Layer 1 already records the NDS signal at %L") ;
  (* Write the sentinel while NDS is not activated on chain: the durable
     storage keeps it, but it has no effect. *)
  let* _ = send_commands ?src client rollup_node [Cmd.activate] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* () = check_durable ~__LOC__ rollup_node sentinel_key (Some "\000") in
  let* _ = check_marker ~__LOC__ rollup_node false in
  let* activation_level =
    enable_nds_signal ?src ~challenge_window node client rollup_node
  in
  (* The node evaluates the block that recorded the signal without the NDS. *)
  let* _ =
    check_marker
      ~__LOC__
      ~block:(string_of_int activation_level)
      rollup_node
      false
  in
  let* () =
    match crossing with
    | `Running_node -> restart_across_activation client ~args [rollup_node]
    | `Restart_at_activation_level ->
        let* () = Sc_rollup_node.terminate rollup_node in
        let* () = Sc_rollup_node.run rollup_node rollup_address args in
        let* () = check_nds_store ~__LOC__ rollup_node in
        let* () = Client.bake_for_and_wait client in
        let* level = Client.level client in
        let* _ =
          Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level
        in
        unit
  in
  (* The first block above the recorded level has no message. The pending
     sentinel alone started the NDS. *)
  let* marker = check_marker ~__LOC__ rollup_node true in
  let* () = check_durable ~__LOC__ rollup_node sentinel_key (Some "\000") in
  (* A second write of the sentinel has no effect on the NDS. *)
  let* _ = send_commands ?src client rollup_node [Cmd.activate] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* marker_after_second_opt_in = check_marker ~__LOC__ rollup_node true in
  Check.(
    (marker_after_second_opt_in = marker)
      (option string)
      ~__LOC__
      ~error_msg:"A second opt-in moved the /pvm/nds_hash marker to %L from %R") ;
  return activation_level

let register_test ~title ~tags f =
  Protocol.register_test
    ~__FILE__
    ~title:(sf "%s - %s" kind title)
    ~tags:(kind :: "nds" :: "dual_state" :: tags)
    ~supports:(Protocol.From_protocol 025)
    ~uses:(fun _protocol ->
      [
        Constant.octez_smart_rollup_node;
        Constant.smart_rollup_installer;
        Constant.WASM.nds_dual_write_kernel;
      ])
    f

(* Outcomes of a simulation of [commands] on the head, read back through the
   durable-storage insights on [keys], hex-decoded. *)
let simulate rollup_node ~keys commands =
  let* {insights; _} =
    Sc_rollup_node.RPC.call rollup_node
    @@ Sc_rollup_rpc.post_global_block_simulate
         ~insight_requests:
           (List.map
              (fun key ->
                `Durable_storage_key
                  (String.split_on_char '/' key
                  |> List.filter (fun segment -> segment <> "")))
              keys)
         (List.map (fun command -> "\001" ^ command) commands)
  in
  return (List.map (Option.map (fun hex -> Hex.to_string (`Hex hex))) insights)

(* The kernel originates the NDS and writes the same keys to both storages.
   The node keeps the two storages coherent across blocks, a simulation, a
   cementation and a restart. *)
let test_dual_writes_stay_coherent =
  register_test
    ~title:"NDS activation and dual writes stay coherent"
    ~tags:["activation"; "coherence"]
  @@ fun protocol ->
  let* ({client; rollup_node; args; challenge_window; _} as setup) =
    setup protocol
  in
  let* activation_level = activate_nds setup in
  let gc_above_activation =
    Sc_rollup_node.wait_for rollup_node "gc_finished.v0" (fun json ->
        let gc_level = JSON.(json |-> "gc_level" |> as_int) in
        if gc_level > activation_level then Some gc_level else None)
  in
  (* Larger than the 2048 bytes that one NDS host call transfers. *)
  let big = String.make 3000 'x' in
  (* The checks run in a later block than the writes. *)
  let* writes_level =
    send_commands
      client
      rollup_node
      Cmd.[write "/dual/k1" "first value"; write "/dual/k2" big]
  in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  (* The kernel records the last outcome only. Thus each check ends a block. *)
  let* _ = send_commands client rollup_node Cmd.[check "/dual/k1"] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* _ = send_commands client rollup_node Cmd.[check "/dual/k2"] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* _ = send_commands client rollup_node Cmd.[nds_hash] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* () =
    check_durable ~__LOC__ rollup_node "/dual/k1" (Some "first value")
  in
  let* () = check_durable ~__LOC__ rollup_node "/dual/k2" (Some big) in
  let* hash_after_writes = durable_value rollup_node nds_db_hash_key in
  Check.(
    (Option.map String.length hash_after_writes = Some 32)
      (option int)
      ~__LOC__
      ~error_msg:"The NDS database hash has %L bytes, expected %R") ;
  let* marker_after_writes = check_marker ~__LOC__ rollup_node true in
  let* state_hash_after_writes = state_hash rollup_node in
  (* An Irmin-only write changes the state hash but not the marker. The NDS
     does not get the key. *)
  let* _ =
    send_commands
      client
      rollup_node
      Cmd.[irmin_write "/dual/k4" "irmin only"; check "/dual/k4"]
  in
  let* () =
    check_outcome ~__LOC__ rollup_node ~expected_error:"KeyNotFound" "error"
  in
  let* () = check_durable ~__LOC__ rollup_node "/dual/k4" (Some "irmin only") in
  let* marker_after_durable_write = check_marker ~__LOC__ rollup_node true in
  Check.(
    (marker_after_durable_write = marker_after_writes)
      (option string)
      ~__LOC__
      ~error_msg:"An Irmin-only write moved the /pvm/nds_hash marker to %L") ;
  let* state_hash_after_durable_write = state_hash rollup_node in
  Check.(
    (state_hash_after_durable_write <> state_hash_after_writes)
      string
      ~__LOC__
      ~error_msg:"An Irmin-only write left the state hash at %L") ;
  (* An NDS-only write changes the state hash only through the marker. *)
  let* _ =
    send_commands
      client
      rollup_node
      Cmd.[nds_write "/dual/k3" "nds only"; nds_hash]
  in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* () = check_durable ~__LOC__ rollup_node "/dual/k3" None in
  let* marker_after_nds_write = check_marker ~__LOC__ rollup_node true in
  Check.(
    (marker_after_nds_write <> marker_after_writes)
      (option string)
      ~__LOC__
      ~error_msg:"An NDS-only write left the /pvm/nds_hash marker at %L") ;
  let* hash_after_nds_write = durable_value rollup_node nds_db_hash_key in
  Check.(
    (hash_after_nds_write <> hash_after_writes)
      (option string)
      ~__LOC__
      ~error_msg:"An NDS-only write left the NDS database hash at %L") ;
  let* state_hash_after_nds_write = state_hash rollup_node in
  Check.(
    (state_hash_after_nds_write <> state_hash_after_durable_write)
      string
      ~__LOC__
      ~error_msg:"An NDS-only write left the state hash at %L") ;
  (* A simulation on the head sees its own NDS write, but does not change the
     live state. *)
  let* simulated =
    simulate
      rollup_node
      ~keys:[nds_db_hash_key; result_key]
      Cmd.[nds_write "/dual/k2" "simulated"; nds_hash]
  in
  (match simulated with
  | [simulated_hash; simulated_result] ->
      Check.(
        (simulated_result = Some "ok")
          (option string)
          ~__LOC__
          ~error_msg:"The simulated commands recorded %L, expected %R") ;
      Check.(
        (simulated_hash <> hash_after_nds_write)
          (option string)
          ~__LOC__
          ~error_msg:"The simulated NDS write left the database hash at %L")
  | _ -> Test.fail ~__LOC__ "Expected two simulation insights") ;
  let* marker_after_simulation = check_marker ~__LOC__ rollup_node true in
  Check.(
    (marker_after_simulation = marker_after_nds_write)
      (option string)
      ~__LOC__
      ~error_msg:"A simulation moved the live /pvm/nds_hash marker to %L") ;
  let* state_hash_after_simulation = state_hash rollup_node in
  Check.(
    (state_hash_after_simulation = state_hash_after_nds_write)
      string
      ~__LOC__
      ~error_msg:"A simulation moved the live state hash to %L") ;
  let* _ = send_commands client rollup_node Cmd.[check "/dual/k2"] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* _ = send_commands client rollup_node Cmd.[nds_hash] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* hash_after_simulation = durable_value rollup_node nds_db_hash_key in
  Check.(
    (hash_after_simulation = hash_after_nds_write)
      (option string)
      ~__LOC__
      ~error_msg:"A simulation changed the live NDS database hash to %L") ;
  (* A dual delete clears both sides. *)
  let* _ = send_commands client rollup_node Cmd.[delete "/dual/k1"] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* () = check_durable ~__LOC__ rollup_node "/dual/k1" None in
  (* Layer 1 executes an outbox message of a state with the NDS. The output
     proof covers only the Irmin half, because Layer 1 reads output proofs
     with no NDS signal. Layer 1 already recorded the signal, so only the
     proof matters here. *)
  let* signal_level = send_commands client rollup_node [Cmd.signal] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* _ =
    cement_and_execute_outbox
      ~challenge_window
      ~outbox_level:signal_level
      client
      rollup_node
  in
  (* The node publishes commitments over the state with the NDS, and Layer 1
     cements them. The cemented commitment has the state hash of the node.
     The cemented block stays readable after the GC at that cementation. *)
  let* () =
    bake_until
      ~__LOC__
      ~remaining:((2 * (commitment_period + challenge_window)) + 6)
      ~what:"waiting for a commitment over the dual writes to be cemented"
      (fun () ->
        let* _hash, lcc_level =
          last_cemented_commitment_hash_with_level
            ~sc_rollup:rollup_address
            client
        in
        return (lcc_level >= writes_level))
      client
      rollup_node
  in
  let* lcc_hash, lcc_level =
    last_cemented_commitment_hash_with_level ~sc_rollup:rollup_address client
  in
  let* {compressed_state; inbox_level; _} =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_smart_rollups_smart_rollup_commitment
         ~sc_rollup:rollup_address
         ~hash:lcc_hash
         ()
  in
  Check.(
    (inbox_level = lcc_level)
      int
      ~__LOC__
      ~error_msg:"The cemented commitment is for inbox level %L, expected %R") ;
  let cemented_block = string_of_int lcc_level in
  let* cemented_state_hash = state_hash ~block:cemented_block rollup_node in
  Check.(
    (cemented_state_hash = compressed_state)
      string
      ~__LOC__
      ~error_msg:
        "The node's state hash at the cemented level is %L, Layer 1 cemented %R") ;
  let* _ = check_marker ~__LOC__ ~block:cemented_block rollup_node true in
  let* () =
    check_durable
      ~__LOC__
      ~block:cemented_block
      rollup_node
      "/dual/k2"
      (Some big)
  in
  (* The node ran a GC above the activation level before the restart. *)
  let* gc_level = gc_above_activation in
  Log.info "GC finished for level %d, above the activation level" gc_level ;
  (* The NDS survives a plain restart of the node. *)
  let* level_before_restart = Client.level client in
  let* hash_before_restart =
    state_hash ~block:(string_of_int level_before_restart) rollup_node
  in
  let* () = Sc_rollup_node.terminate rollup_node in
  let* () = Sc_rollup_node.run rollup_node rollup_address args in
  (* A restarted node reports progress only after it processes a block. *)
  let* () = Client.bake_for_and_wait client in
  let* level = Client.level client in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level in
  let* hash_after_restart =
    state_hash ~block:(string_of_int level_before_restart) rollup_node
  in
  Check.(
    (hash_after_restart = hash_before_restart)
      string
      ~__LOC__
      ~error_msg:"The state hash is %L after restart, was %R before") ;
  let* _ = send_commands client rollup_node Cmd.[check "/dual/k2"] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  (* After an unclean stop, the node replays from its last commit and gets
     the same state, marker included. *)
  let* level_before_kill = Client.level client in
  let block_before_kill = string_of_int level_before_kill in
  let* hash_before_kill = state_hash ~block:block_before_kill rollup_node in
  let* marker_before_kill =
    check_marker ~__LOC__ ~block:block_before_kill rollup_node true
  in
  let* () = Sc_rollup_node.kill rollup_node in
  let* () = Sc_rollup_node.run ~restart:true rollup_node rollup_address args in
  let* () = Client.bake_for_and_wait client in
  let* level = Client.level client in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level in
  let* hash_after_kill = state_hash ~block:block_before_kill rollup_node in
  Check.(
    (hash_after_kill = hash_before_kill)
      string
      ~__LOC__
      ~error_msg:"The state hash is %L after the crash, was %R before") ;
  let* marker_after_kill =
    check_marker ~__LOC__ ~block:block_before_kill rollup_node true
  in
  Check.(
    (marker_after_kill = marker_before_kill)
      (option string)
      ~__LOC__
      ~error_msg:"The marker is %L after the crash, was %R before") ;
  let* _ = send_commands client rollup_node Cmd.[check "/dual/k2"] in
  check_outcome ~__LOC__ rollup_node "ok"

(* NDS metrics of [rollup_node]: the in-memory registry copies and the live
   registry handles. *)
type nds_metrics = {copies : int; live : (string * int) list}

let nds_metrics rollup_node =
  let addr, port = Sc_rollup_node.metrics rollup_node in
  let*! text = Curl.get_raw (sf "http://%s:%d/metrics" addr port) in
  let labelled_rex =
    rex
      {|^octez_sc_rollup_node_nds_registries\{kind="([a-z_]+)"\} ([0-9.e+]+)$|}
  in
  let copies_rex =
    rex {|^octez_sc_rollup_node_nds_registry_copies ([0-9.e+]+)$|}
  in
  let to_int value = int_of_float (float_of_string value) in
  let lines = String.split_on_char '\n' text in
  let live =
    List.filter_map
      (fun line ->
        line =~** labelled_rex
        |> Option.map (fun (kind, value) -> (kind, to_int value)))
      lines
  in
  let copies =
    match List.filter_map (fun line -> line =~* copies_rex) lines with
    | [copies] -> to_int copies
    | _ -> Test.fail ~__LOC__ "Expected one sample of nds_registry_copies"
  in
  return {copies; live}

(* The NDS registries that the node copies over [run]. *)
let measure rollup_node run =
  let* before = nds_metrics rollup_node in
  let* () = run () in
  let* after = nds_metrics rollup_node in
  return (after.copies - before.copies, after)

(* The node evaluates blocks with NDS writes and serves RPCs that read the
   state of an activated rollup. Neither copies an NDS registry. *)
let test_registry_copies_per_block =
  register_test
    ~title:"NDS registry copies per block"
    ~tags:["metrics"; "copies"]
  @@ fun protocol ->
  let* ({client; rollup_node; _} as setup) = setup protocol in
  let* _activation_level = activate_nds setup in
  let* _ = send_commands client rollup_node Cmd.[write "/dual/k0" "v0"] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let blocks = 6 in
  let* copies, after =
    measure rollup_node @@ fun () ->
    Lwt_list.iter_s
      (fun i ->
        let* _ =
          send_commands
            client
            rollup_node
            Cmd.[write (sf "/dual/k%d" i) (sf "v%d" i)]
        in
        unit)
      (range 1 blocks)
  in
  List.iter
    (fun (kind, live) -> Log.info "Live NDS %s handles: %d" kind live)
    after.live ;
  Log.info "NDS registry copies: %d over %d blocks" copies blocks ;
  Check.(
    (copies = 0)
      int
      ~__LOC__
      ~error_msg:"The node copied %L NDS registries over the blocks") ;
  let rpcs = 3 in
  let* copies, _ =
    measure rollup_node @@ fun () ->
    Lwt_list.iter_s
      (fun i ->
        let* () =
          check_durable
            ~__LOC__
            rollup_node
            (sf "/dual/k%d" i)
            (Some (sf "v%d" i))
        in
        let* _ = state_hash rollup_node in
        unit)
      (range 1 rpcs)
  in
  Check.(
    (copies = 0)
      int
      ~__LOC__
      ~error_msg:"The node copied %L NDS registries to serve RPCs") ;
  unit

(** Make the Layer 1 endpoint of [node] refuse both reads of the signals. *)
let refuse_signal_reads node =
  let* () = Node.terminate node in
  let acl =
    JSON.annotate ~origin:"acl"
    @@ `A
         [
           `O
             [
               ("address", `String (Node.rpc_host node));
               ( "blacklist",
                 `A
                   [
                     `String "GET /chains/*/blocks/*/context/raw/bytes/**";
                     `String
                       "GET \
                        /chains/*/blocks/*/context/smart_rollups/all/signals";
                   ] );
             ];
         ]
  in
  let* () =
    Node.Config_file.update node (JSON.update "rpc" (JSON.put ("acl", acl)))
  in
  let* () = Node.run node [] in
  let* () = Node.wait_for_ready node in
  let* response =
    Node.RPC.call_raw node
    @@ RPC_core.make
         GET
         [
           "chains";
           "main";
           "blocks";
           "head";
           "context";
           "smart_rollups";
           "all";
           "signals";
         ]
         Fun.id
  in
  Check.(
    (response.RPC_core.code = 401)
      int
      ~__LOC__
      ~error_msg:"The endpoint answered the signals RPC with %L, expected %R") ;
  unit

(** Make the Layer 1 endpoint of [node] serve the reads of the signals. *)
let serve_signal_reads node =
  let* () = Node.terminate node in
  let* () =
    Node.Config_file.update
      node
      (JSON.update "rpc" (fun rpc ->
           JSON.filter_object rpc (fun key _ -> key <> "acl")))
  in
  let* () = Node.run node [] in
  Node.wait_for_ready node

(* A node that stopped at the first block above the activation level stored
   the signal when it processed the block that carries it. It restarts on the
   dual backend while the Layer 1 endpoint refuses both reads of the
   signals. *)
let test_restart_needs_no_signals_read =
  register_test
    ~title:"a restart at the activation level needs no read of the signals"
    ~tags:["activation"; "restart"]
  @@ fun protocol ->
  let* {node; client; rollup_node; args; challenge_window; _} =
    setup protocol
  in
  let* _ = send_commands client rollup_node [Cmd.activate] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* _activation_level =
    enable_nds_signal ~challenge_window node client rollup_node
  in
  let stopped =
    Sc_rollup_node.check_error
      ~msg:(rex "Restart the node to evaluate block")
      rollup_node
  in
  let* () = Client.bake_for_and_wait client in
  let* () = stopped in
  let* () = refuse_signal_reads node in
  let* () = Sc_rollup_node.run ~restart:true rollup_node rollup_address args in
  let* () = check_nds_store ~__LOC__ rollup_node in
  let* () = Client.bake_for_and_wait client in
  let* level = Client.level client in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level in
  (* The pending sentinel started the NDS at the first block above the
     activation level. *)
  let* _ = check_marker ~__LOC__ rollup_node true in
  unit

(** A new observer of the rollup, with the installer's preimages. *)
let create_observer ?(name = "observer") {node; client; preimages_dir; _} =
  let observer =
    Sc_rollup_node.create
      Observer
      node
      ~base_dir:(Client.base_dir client)
      ~kind
      ~name
  in
  (* The observer needs the installer's preimages to boot the kernel. *)
  let* () =
    Process.run
      "cp"
      [
        "-R";
        preimages_dir;
        Filename.concat (Sc_rollup_node.data_dir observer) kind;
      ]
  in
  return observer

(* The first start of a node on a rollup reads the signals at the head of the
   Layer 1 endpoint, because the protocol of its genesis has signals. A node
   does not start while the endpoint refuses both reads. *)
let test_first_start_needs_signals_read =
  register_test
    ~title:"a first start needs a read of the signals"
    ~tags:["activation"; "bootstrap"]
  @@ fun protocol ->
  let* ({node; client; rollup_node; args; _} as setup) = setup protocol in
  let* () = Sc_rollup_node.terminate rollup_node in
  let* () = refuse_signal_reads node in
  let* observer = create_observer setup in
  let* () = Sc_rollup_node.run ~wait_ready:false observer rollup_address args in
  let* () =
    Sc_rollup_node.check_error
      ~msg:(rex "The Layer 1 endpoint does not serve")
      observer
  in
  let* () = serve_signal_reads node in
  let* () = Sc_rollup_node.run ~restart:true observer rollup_address args in
  let* () = Client.bake_for_and_wait client in
  let* level = Client.level client in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. observer level in
  unit

(* A rollup originated above the activation level has NDS activated on chain
   from its genesis. Its first node reads the signal at the head of the Layer
   1 endpoint and opens the dual backend at once, with no stop. *)
let test_rollup_originated_after_signal =
  register_test
    ~title:"a rollup originated after the signal starts on the dual backend"
    ~tags:["activation"; "bootstrap"]
  @@ fun protocol ->
  let* {node; client; rollup_node; challenge_window; _} = setup protocol in
  let* activation_level =
    enable_nds_signal ~challenge_window node client rollup_node
  in
  (* The canonical rollup's node stops above the level, and is not needed. *)
  let* () = Sc_rollup_node.terminate rollup_node in
  let data_dir = Temp.dir "late-rollup-data-dir" in
  let* {boot_sector; output = boot_sector_file; _} =
    prepare_installer_kernel
      ~preimages_dir:(Filename.concat data_dir kind)
      Constant.WASM.nds_dual_write_kernel
  in
  let* late_address =
    originate_sc_rollup ~kind ~boot_sector ~alias:"late_rollup" client
  in
  let* genesis_level = Client.level client in
  Check.(
    (genesis_level > activation_level)
      int
      ~__LOC__
      ~error_msg:"The rollup originated at %L, not above the signal at %R") ;
  let late =
    Sc_rollup_node.create
      Observer
      node
      ~data_dir
      ~base_dir:(Client.base_dir client)
      ~kind
      ~name:"late_rollup_node"
  in
  let* () =
    Sc_rollup_node.run late late_address [Boot_sector_file boot_sector_file]
  in
  let* () = check_nds_store ~__LOC__ late in
  let* _ = send_commands client late [Cmd.activate] in
  let* () = check_outcome ~__LOC__ late "ok" in
  let* () = Client.bake_for_and_wait client in
  let* level = Client.level client in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. late level in
  let* _ = check_marker ~__LOC__ late true in
  unit

(* The NDS signal that a node stored travels in its snapshot. The import
   checks it against Layer 1, so they need an endpoint that serves one read
   of the signals. A node imported at the activation level then makes the
   one-time backend change. *)
let test_snapshot_import_checks_signal =
  register_test
    ~title:"snapshot import checks the stored signal"
    ~tags:["activation"; "snapshot"]
  @@ fun protocol ->
  let* ({node; client; rollup_node; args; challenge_window; _} as setup) =
    setup protocol
  in
  let* _ = send_commands client rollup_node [Cmd.activate] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* activation_level =
    enable_nds_signal ~challenge_window node client rollup_node
  in
  (* The head is at the activation level: its state has no NDS marker. *)
  let* snapshot_file =
    Sc_rollup_node.export_snapshot rollup_node (Temp.dir "nds_snapshot")
    |> Runnable.run
  in
  (* The import checks need the last commitment of the snapshot on Layer 1. *)
  let* () = restart_across_activation client ~args [rollup_node] in
  let* () =
    repeat (2 * commitment_period) (fun () ->
        let* () = Client.bake_for_and_wait client in
        let* level = Client.level client in
        let* _ =
          Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level
        in
        unit)
  in
  let* () = Sc_rollup_node.terminate rollup_node in
  let* observer = create_observer setup in
  let* () = refuse_signal_reads node in
  let*? import = Sc_rollup_node.import_snapshot observer ~snapshot_file in
  let* () =
    Process.check_error
      ~msg:(rex "Cannot check the NDS signal of the snapshot")
      import
  in
  let* () = serve_signal_reads node in
  (* The failed import left its data in the first observer. *)
  let* observer = create_observer ~name:"observer2" setup in
  let*! () = Sc_rollup_node.import_snapshot observer ~snapshot_file in
  (* The imported head is at the activation level, with the signal stored. *)
  let* () = Sc_rollup_node.run ~wait_ready:false observer rollup_address args in
  let* () =
    Sc_rollup_node.check_error
      ~msg:(rex "Restart the node to evaluate block")
      observer
  in
  let* () = Sc_rollup_node.run ~restart:true observer rollup_address args in
  let* () = check_nds_store ~__LOC__ observer in
  let* level = Client.level client in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. observer level in
  let* _ =
    check_marker
      ~__LOC__
      ~block:(string_of_int (activation_level + 1))
      observer
      true
  in
  (* The export leaves out the NDS store that the observer holds. *)
  let* snapshot_file =
    Sc_rollup_node.export_snapshot
      ~level:(string_of_int activation_level)
      observer
      (Temp.dir "nds_snapshot_without_store")
    |> Runnable.run
  in
  let* observer3 = create_observer ~name:"observer3" setup in
  let*! () = Sc_rollup_node.import_snapshot observer3 ~snapshot_file in
  check_nds_store ~exists:false ~__LOC__ observer3

(* The target has no committed context; the last one below holds the marker. *)
let test_snapshot_export_checks_last_committed_context =
  register_test
    ~title:"snapshot export checks the last committed context"
    ~tags:["activation"; "snapshot"; "commit_on"]
  @@ fun protocol ->
  let* ({client; rollup_node; args; _} as setup) = setup protocol in
  let* _activation_level = activate_nds setup in
  let* _ = send_commands client rollup_node Cmd.[write "/dual/k1" "value"] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* observer = create_observer ~name:"sparse_observer" setup in
  let args = args @ [Commit_on Commitment; L1_monitor_finalized] in
  let* () = Sc_rollup_node.run observer rollup_address args in
  let* () =
    Sc_rollup_node.check_error
      ~msg:(rex "Restart the node to evaluate block")
      observer
  in
  let* () = Sc_rollup_node.run ~restart:true observer rollup_address args in
  (* The observer processes the finalized blocks of Layer 1 only. *)
  let finalized_without_context () =
    let* level = Client.level client in
    let* _ = Sc_rollup_node.wait_for_level ~timeout:300. observer (level - 2) in
    let* finalized =
      Sc_rollup_node.RPC.call observer
      @@ RPC_core.make GET ["global"; "block"; "finalized"] Fun.id
    in
    return JSON.(finalized |-> "context" |> is_null)
  in
  let* () = repeat 2 (fun () -> Client.bake_for_and_wait client) in
  let* () =
    bake_until
      ~__LOC__
      ~remaining:1
      ~what:"waiting for a finalized block with no committed context"
      finalized_without_context
      client
      rollup_node
  in
  let*? export =
    Sc_rollup_node.export_snapshot observer (Temp.dir "nds_snapshot")
  in
  Process.check_error
    ~msg:(rex "Cannot export a snapshot of a state in which the kernel")
    export

(** A new observer of the rollup. It syncs from genesis, makes the one-time
    backend change, and then processes the head. *)
let start_observer ?name ({client; args; _} as setup) =
  let* observer = create_observer ?name setup in
  let* () = Sc_rollup_node.run observer rollup_address args in
  let* () =
    Sc_rollup_node.check_error
      ~msg:(rex "Restart the node to evaluate block")
      observer
  in
  let* () = Sc_rollup_node.run ~restart:true observer rollup_address args in
  let* () = Client.bake_for_and_wait client in
  let* level = Client.level client in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. observer level in
  return observer

(** [a] and [b] agree on the state hash of every block from [from] to the
    head. *)
let check_same_state_hashes ~__LOC__ ~from client a b =
  let* head = Client.level client in
  Lwt_list.iter_s
    (fun level ->
      let block = string_of_int level in
      let* hash_a = state_hash ~block a in
      let* hash_b = state_hash ~block b in
      Check.(
        (hash_b = hash_a)
          string
          ~__LOC__
          ~error_msg:
            (sf
               "At level %d, %s has state hash %%L while %s has %%R"
               level
               (Sc_rollup_node.name b)
               (Sc_rollup_node.name a))) ;
      unit)
    (List.init (head - from + 1) (fun i -> from + i))

(* A node that syncs from scratch on a rollup with the NDS makes the same
   one-time backend change. It agrees with the operator on every block after
   the activation. The operator crosses the activation level at a restart,
   which opens the dual backend without the stop. *)
let test_fresh_node_syncs_activated_rollup =
  register_test
    ~title:"a fresh node syncs an NDS-activated rollup"
    ~tags:["activation"; "sync"]
  @@ fun protocol ->
  let* ({client; rollup_node; _} as setup) = setup protocol in
  let* activation_level =
    activate_nds ~crossing:`Restart_at_activation_level setup
  in
  let* _ =
    send_commands client rollup_node Cmd.[write "/dual/k1" "value"; nds_hash]
  in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* observer = start_observer setup in
  let* () =
    check_same_state_hashes
      ~__LOC__
      ~from:(activation_level + 1)
      client
      rollup_node
      observer
  in
  let* operator_nds_hash = durable_value rollup_node nds_db_hash_key in
  let* observer_nds_hash = durable_value observer nds_db_hash_key in
  Check.(
    (observer_nds_hash = operator_nds_hash)
      (option string)
      ~__LOC__
      ~error_msg:"The observer's NDS database hash is %L, the operator's is %R") ;
  unit

(* -------------------------------------------------------------------- *)
(* Refutation: the proof Layer 1 verifies                               *)
(* -------------------------------------------------------------------- *)

type refutation_move =
  | Start
  | Proof of string  (** [pvm_step], hex *)
  | Timeout

(** The applied refutation moves in the block at [level], with the source of
    the operation: the start of a game, the [pvm_step] of a proof step, and
    timeouts. *)
let refutation_moves_in_block node ~level =
  let* operations =
    Node.RPC.call node
    @@ RPC.get_chain_block_operations ~block:(string_of_int level) ()
  in
  JSON.(operations |=> 3 |> as_list)
  |> List.concat_map (fun operation ->
         JSON.(operation |-> "contents" |> as_list))
  |> List.filter_map (fun contents ->
         let applied =
           JSON.(
             contents |-> "metadata" |-> "operation_result" |-> "status"
             |> as_string_opt)
           = Some "applied"
         in
         let source = JSON.(contents |-> "source" |> as_string) in
         match JSON.(contents |-> "kind" |> as_string) with
         | _ when not applied -> None
         | "smart_rollup_timeout" -> Some (source, Timeout)
         | "smart_rollup_refute" -> (
             let refutation = JSON.(contents |-> "refutation") in
             match JSON.(refutation |-> "refutation_kind" |> as_string) with
             | "start" -> Some (source, Start)
             | _ ->
                 JSON.(refutation |-> "step" |-> "pvm_step")
                 |> JSON.as_string_opt
                 |> Option.map (fun pvm_step -> (source, Proof pvm_step)))
         | _ -> None)
  |> return

(** The compact tag byte of a serialised PVM proof. The [Dual] variant of the
    dual-state machine uses a value that no bare Irmin proof uses. *)
let dual_proof_tag = 4

let proof_tag pvm_step = int_of_string ("0x" ^ String.sub pvm_step 0 2)

(** Bake until the game of the honest operator ends. Wait only for the
    honest node: the head of a losing node may stop, so a wait on it before
    each bake would block. Returns the game as Layer 1 first showed it, and
    the refutation moves that reached Layer 1 during the game. *)
let play_game_to_the_end ~__LOC__ client node rollup_node =
  let rec loop ~game ~remaining proofs =
    if remaining = 0 then
      Test.fail
        ~__LOC__
        "The refutation game did not %s in time"
        (if Option.is_some game then "conclude" else "start") ;
    let* () = Client.bake_for_and_wait client in
    let* level = Client.level client in
    let* _ = Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level in
    let* new_proofs = refutation_moves_in_block node ~level in
    let proofs = new_proofs @ proofs in
    let* games =
      Client.RPC.call client
      @@ RPC.get_chain_block_context_smart_rollups_smart_rollup_staker_games
           ~staker:Constant.bootstrap1.public_key_hash
           rollup_address
           ()
    in
    match (game, JSON.as_list games) with
    | Some game, [] -> return (game, proofs)
    | None, first :: _ ->
        loop
          ~game:(Some JSON.(first |-> "game"))
          ~remaining:(remaining - 1)
          proofs
    | _ -> loop ~game ~remaining:(remaining - 1) proofs
  in
  loop ~game:None ~remaining:250 []

let check_bond ~__LOC__ client ~who pkh expected =
  let* bond =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_contract_frozen_bonds ~id:pkh ()
  in
  Check.(
    (bond = expected)
      Tez.typ
      ~__LOC__
      ~error_msg:("The " ^ who ^ " player's frozen bond is %L, expected %R")) ;
  unit

(** Run a refutation game between the operator and a node that cheats at the
    block with [cheat_command]. Check that the honest proof that Layer 1
    verified has the expected shape. With [nds], the kernel originates the
    NDS first, so a [Dual] proof proves the disputed tick. Without [nds],
    both nodes stay on Irmin. The protocol then verifies an [Irmin_only]
    proof from a single-state node with the dual machine. *)
let rec refutation_scenario ~nds protocol =
  (* A large timeout period, so that a loser that is late under load does not
     time out before it plays its proof. The honest node must win by proof,
     not by timeout. *)
  let* ({client; node; rollup_node; args; preimages_dir; _} as setup) =
    setup ~timeout:500 protocol
  in
  let src = Constant.bootstrap4.alias in
  let* () =
    if nds then
      let* _ = activate_nds ~src setup in
      let* _ =
        send_commands ~src client rollup_node Cmd.[write "/dual/k0" "v0"]
      in
      check_outcome ~__LOC__ rollup_node "ok"
    else unit
  in
  let* level = Client.level client in
  let cheat_level = level + 4 in
  (* Message 3 is the end-of-level marker. The WASM PVM runs the kernel after
     it collects the whole inbox, so all kernel ticks of the level belong to
     this message. Tick 10_000_000 is in that run. *)
  let loser =
    Sc_rollup_node.create
      Operator
      node
      ~base_dir:(Client.base_dir client)
      ~kind
      ~default_operator:Constant.bootstrap2.alias
      ~name:"loser"
      ~loser_mode:(sf "%d 3 10_000_000" cheat_level)
      ~allow_degraded:true
  in
  let* () =
    Process.run
      "cp"
      [
        "-R"; preimages_dir; Filename.concat (Sc_rollup_node.data_dir loser) kind;
      ]
  in
  let* () = Sc_rollup_node.run loser rollup_address args in
  let* () =
    if nds then
      let* () =
        Sc_rollup_node.check_error
          ~msg:(rex "Restart the node to evaluate block")
          loser
      in
      Sc_rollup_node.run ~restart:true loser rollup_address args
    else unit
  in
  let* () =
    bake_until
      ~__LOC__
      ~remaining:10
      ~what:"reaching the block before the cheat"
      (fun () ->
        let* level = Client.level client in
        return (level >= cheat_level - 1))
      client
      loser
  in
  let cheat_command =
    if nds then Cmd.write "/dual/k1" "v1" else Cmd.irmin_write "/dual/k1" "v1"
  in
  let* level = send_commands ~src client rollup_node [cheat_command] in
  Check.(
    (level = cheat_level)
      int
      ~__LOC__
      ~error_msg:"The cheat command landed at level %L, expected %R") ;
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. loser level in
  let* _game, proofs = play_game_to_the_end ~__LOC__ client node rollup_node in
  let* () = check_refutation_outcome ~__LOC__ ~nds client proofs in
  unit

(** Check that the honest player kept its bond and the dishonest player lost
    it. Check also that every proof of the honest node that Layer 1 applied
    has the shape that [nds] requires. *)
and check_refutation_outcome ~__LOC__ ~nds client proofs =
  let* {stake_amount; _} = get_sc_rollup_constants client in
  let* () =
    check_bond
      ~__LOC__
      client
      ~who:"honest"
      Constant.bootstrap1.public_key_hash
      stake_amount
  in
  let* () =
    check_bond
      ~__LOC__
      client
      ~who:"dishonest"
      Constant.bootstrap2.public_key_hash
      Tez.zero
  in
  let honest_proofs =
    List.filter_map
      (function
        | source, Proof pvm_step
          when source = Constant.bootstrap1.public_key_hash ->
            Some pvm_step
        | _ -> None)
      proofs
  in
  let sources_of move =
    List.filter_map
      (fun (source, m) -> if m = move then Some source else None)
      proofs
    |> String.concat ", "
  in
  if honest_proofs = [] then
    Test.fail
      ~__LOC__
      "Layer 1 applied no proof from the honest node. The game was started by \
       %s, whoever starts leaves the final move to the other player; timeouts \
       were injected by %s."
      (sources_of Start)
      (match sources_of Timeout with "" -> "nobody" | s -> s) ;
  Log.info "Layer 1 applied %d honest proof(s)" (List.length honest_proofs) ;
  List.iter
    (fun pvm_step ->
      let is_dual = proof_tag pvm_step = dual_proof_tag in
      Check.(
        (is_dual = nds)
          bool
          ~__LOC__
          ~error_msg:"The honest proof is a Dual proof: %L, expected %R"))
    honest_proofs ;
  unit

let test_dual_proof_wins_refutation =
  register_test
    ~title:"a Dual proof wins a refutation game on Layer 1"
    ~tags:["refutation"; "proof"]
  @@ refutation_scenario ~nds:true

let test_irmin_only_proof_wins_refutation =
  register_test
    ~title:"an Irmin-only proof wins a refutation game on Layer 1"
    ~tags:["refutation"; "proof"; "irmin_only"]
  @@ refutation_scenario ~nds:false

(* -------------------------------------------------------------------- *)
(* Reorganization                                                       *)
(* -------------------------------------------------------------------- *)

(* A second Layer 1 node, peer of [node]. [diverge ~branch1 ~branch2]
   disconnects the nodes, and runs [branch1] on the first node and [branch2]
   on the second node. Then it bakes one more block on the second node, so
   that its branch is longer. [reorg ()] connects the nodes again, and the
   first node changes to the branch of the second node. *)
(* Activate the sentinel, record the signal, and wait for its cementation. *)
let prepare_signal client rollup_node =
  let* _ = send_commands client rollup_node [Cmd.activate] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* signal_level = send_commands client rollup_node [Cmd.signal] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* () =
    bake_until
      ~__LOC__
      ~remaining:((2 * (commitment_period + challenge_window)) + 4)
      ~what:"waiting for the cementation of the signal outbox message"
      (fun () ->
        let* _hash, lcc_level =
          last_cemented_commitment_hash_with_level
            ~sc_rollup:rollup_address
            client
        in
        return (lcc_level >= signal_level))
      client
      rollup_node
  in
  let* proof =
    Sc_rollup_node.RPC.call rollup_node
    @@ Sc_rollup_rpc.outbox_proof_simple
         ~outbox_level:signal_level
         ~message_index:0
         ()
  in
  let {Sc_rollup_rpc.commitment_hash; proof} =
    match proof with Some p -> p | None -> Test.fail "no outbox proof"
  in
  return (fun client ->
      Client.Sc_rollup.execute_outbox_message
        ~burn_cap:(Tez.of_int 10)
        ~rollup:rollup_address
        ~src:Constant.bootstrap3.alias
        ~commitment_hash
        ~proof
        client)

let setup_reorg node client =
  let nodes_args =
    Node.[Synchronisation_threshold 0; History_mode Archive; No_bootstrap_peers]
  in
  let* node2, client2 = Client.init_with_node ~nodes_args `Client () in
  let* () = Client.Admin.trust_address client ~peer:node2
  and* () = Client.Admin.trust_address client2 ~peer:node in
  let* () = Client.Admin.connect_address client ~peer:node2 in
  let* level = Node.get_level node in
  let* _ = Node.wait_for_level node2 level in
  let diverge ~branch1 ~branch2 =
    let* identity2 = Node.wait_for_identity node2 in
    let* () = Client.Admin.kick_peer client ~peer:identity2 in
    let* () = branch1 client in
    let* () = branch2 client2 in
    let* head1 = Client.RPC.call client @@ RPC.get_chain_block_hash ()
    and* head2 = Client.RPC.call client2 @@ RPC.get_chain_block_hash () in
    Check.(
      (head1 <> head2)
        string
        ~__LOC__
        ~error_msg:"The two Layer 1 nodes did not diverge") ;
    Client.bake_for_and_wait client2
  in
  let reorg () =
    let* level2 = Node.get_level node2 in
    let* () = Client.Admin.connect_address client ~peer:node2 in
    let* _ = Node.wait_for_level node level2 in
    let* head1 = Client.RPC.call client @@ RPC.get_chain_block_hash ()
    and* head2 = Client.RPC.call client2 @@ RPC.get_chain_block_hash () in
    Check.(
      (head1 = head2)
        string
        ~__LOC__
        ~error_msg:"The first Layer 1 node is still on %L, expected %R") ;
    return level2
  in
  return (diverge, reorg, node2)

(* The node stops on a block that Layer 1 then replaces by a branch that
   records the signal. It restarts against a Layer 1 node that never had the
   replaced block. It stored no signal, so it opens the Irmin-only backend.
   On the new branch, it then finds the signal and makes the expected switch. *)
let test_restart_on_replaced_head =
  register_test
    ~title:"a restart after Layer 1 replaced the last block of the node"
    ~tags:["reorg"; "restart"]
  @@ fun protocol ->
  let* {node; client; rollup_node; args; _} = setup protocol in
  let* execute_signal = prepare_signal client rollup_node in
  let* diverge, _reorg, node2 = setup_reorg node client in
  let* () =
    diverge
      ~branch1:(fun client ->
        let* () = Client.bake_for_and_wait client in
        let* level = Client.level client in
        let* _ =
          Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level
        in
        unit)
      ~branch2:(fun client2 ->
        let*! () = execute_signal client2 in
        Client.bake_for_and_wait client2)
  in
  let* signals = l1_signals node2 in
  Check.(
    (List.assoc_opt nds_signal signals <> None)
      (option int)
      ~__LOC__
      ~error_msg:"The second Layer 1 node records no signal") ;
  let endpoint = Client.string_of_endpoint ~hostname:true (Node node2) in
  let* () =
    Sc_rollup_node.run ~restart:true ~endpoint rollup_node rollup_address args
  in
  let* () =
    Lwt.pick
      [
        Sc_rollup_node.check_error
          ~msg:(rex "Restart the node to evaluate block")
          rollup_node;
        (let* () = Lwt_unix.sleep 120. in
         Test.fail
           ~__LOC__
           "The node did not stop at the first block above the signal");
      ]
  in
  let* () =
    Sc_rollup_node.run ~restart:true ~endpoint rollup_node rollup_address args
  in
  let* () = check_nds_store ~__LOC__ rollup_node in
  let* level2 = Node.get_level node2 in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:30. rollup_node level2 in
  let* head2 = Node.RPC.call node2 @@ RPC.get_chain_block_hash () in
  let* l2_head =
    Sc_rollup_node.RPC.call rollup_node
    @@ Sc_rollup_rpc.get_global_block_hash ()
  in
  Check.(
    (JSON.as_string l2_head = head2)
      string
      ~__LOC__
      ~error_msg:"The node follows %L, expected the head %R of the endpoint") ;
  unit

(* Layer 1 replaces the genesis block of a rollup originated after the signal. *)
let test_replaced_genesis_keeps_signal =
  register_test
    ~title:"a replaced genesis block keeps the signal"
    ~tags:["reorg"; "bootstrap"]
  @@ fun protocol ->
  let* {node; client; rollup_node; challenge_window; _} = setup protocol in
  let* _activation_level =
    enable_nds_signal ~challenge_window node client rollup_node
  in
  let* () = Sc_rollup_node.terminate rollup_node in
  let data_dir = Temp.dir "late-rollup-data-dir" in
  let* {boot_sector; output = boot_sector_file; _} =
    prepare_installer_kernel
      ~preimages_dir:(Filename.concat data_dir kind)
      Constant.WASM.nds_dual_write_kernel
  in
  let* diverge, reorg, node2 = setup_reorg node client in
  let* late_address =
    Client.Sc_rollup.originate
      ~burn_cap:(Tez.of_int 9999999)
      ~alias:"late_rollup"
      ~src:Constant.bootstrap1.alias
      ~kind
      ~parameters_ty:"string"
      ~boot_sector
      client
  in
  (* Both Layer 1 nodes include the origination in their genesis block. *)
  let* () =
    let rec wait_origination remaining =
      let* pending =
        Node.RPC.call node2 @@ RPC.get_chain_mempool_pending_operations ()
      in
      let originated =
        JSON.(pending |-> "validated" |> as_list)
        |> List.exists (fun op ->
               JSON.(
                 op |-> "contents" |> as_list
                 |> List.exists (fun content ->
                        content |-> "kind" |> as_string
                        = "smart_rollup_originate")))
      in
      if originated then unit
      else if remaining = 0 then
        Test.fail ~__LOC__ "The second Layer 1 node never got the origination"
      else
        let* () = Lwt_unix.sleep 0.5 in
        wait_origination (remaining - 1)
    in
    wait_origination 60
  in
  let late =
    Sc_rollup_node.create
      Observer
      node
      ~data_dir
      ~base_dir:(Client.base_dir client)
      ~kind
      ~name:"late_rollup_node"
  in
  let* level = Client.level client in
  let genesis_level = level + 1 in
  let* () =
    diverge
      ~branch1:(fun client ->
        let* () = Client.bake_for_and_wait client in
        let* () =
          Sc_rollup_node.run
            late
            late_address
            [Boot_sector_file boot_sector_file]
        in
        let* () = check_nds_store ~__LOC__ late in
        let* _ =
          Sc_rollup_node.wait_for_level ~timeout:300. late genesis_level
        in
        unit)
      ~branch2:(fun client2 ->
        (* A second operation makes this genesis block differ. *)
        let* () =
          Client.transfer
            ~amount:Tez.one
            ~giver:Constant.bootstrap4.alias
            ~receiver:Constant.bootstrap5.alias
            client2
        in
        Client.bake_for_and_wait client2)
  in
  let* replaced_genesis =
    Client.RPC.call client @@ RPC.get_chain_block_hash ()
  in
  let* level = reorg () in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. late level in
  let* genesis_hash =
    Sc_rollup_node.RPC.call late
    @@ Sc_rollup_rpc.get_global_block_hash
         ~block:(string_of_int genesis_level)
         ()
  in
  Check.(
    (JSON.as_string genesis_hash <> replaced_genesis)
      string
      ~__LOC__
      ~error_msg:"The genesis block of the node is still %L") ;
  let* _ = send_commands client late [Cmd.activate] in
  let* () = check_outcome ~__LOC__ late "ok" in
  let* () = Client.bake_for_and_wait client in
  let* level = Client.level client in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. late level in
  let* _ = check_marker ~__LOC__ late true in
  unit

(* Layer 1 replaces the block that recorded the signal by a block without it.
   The node processed the first block, so it saw the signal. On the new
   branch, it stays on the Irmin-only backend, the kernel does not originate
   the NDS, and a fresh observer agrees with the node. *)
let test_signal_block_replaced =
  register_test
    ~title:"a reorganization removes the block that recorded the signal"
    ~tags:["reorg"; "signal"]
  @@ fun protocol ->
  let* {node; client; rollup_node; args; preimages_dir; _} = setup protocol in
  let* execute_signal = prepare_signal client rollup_node in
  let* diverge, reorg, _node2 = setup_reorg node client in
  let* () =
    diverge
      ~branch1:(fun client ->
        let*! () = execute_signal client in
        let* () = Client.bake_for_and_wait client in
        let* level = Client.level client in
        let* _ =
          Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level
        in
        let* signals = l1_signals node in
        Check.(
          (List.assoc_opt nds_signal signals = Some level)
            (option int)
            ~__LOC__
            ~error_msg:"Branch 1 records the signal at %L, expected %R") ;
        unit)
      ~branch2:(fun client2 -> Client.bake_for_and_wait client2)
  in
  (* Do not bake after the reorganization: the next block can include the
     execution again from the mempool. *)
  let* level = reorg () in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level in
  let* signals = l1_signals node in
  Check.(
    (List.assoc_opt nds_signal signals = None)
      (option int)
      ~__LOC__
      ~error_msg:"After the reorganization, Layer 1 records the signal at %L") ;
  let* _ = check_marker ~__LOC__ rollup_node false in
  let observer =
    Sc_rollup_node.create
      Observer
      node
      ~base_dir:(Client.base_dir client)
      ~kind
      ~name:"observer"
  in
  let* () =
    Process.run
      "cp"
      [
        "-R";
        preimages_dir;
        Filename.concat (Sc_rollup_node.data_dir observer) kind;
      ]
  in
  let* () = Sc_rollup_node.run observer rollup_address args in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. observer level in
  let block = string_of_int level in
  let* hash_node = state_hash ~block rollup_node in
  let* hash_observer = state_hash ~block observer in
  Check.(
    (hash_node = hash_observer)
      string
      ~__LOC__
      ~error_msg:"The node has the state hash %L, a fresh observer has %R") ;
  unit

(* A new branch records the signal one level lower. The node forgets the
   signal of the replaced block, and stores the one of the new branch. *)
let test_signal_recorded_lower_on_new_branch =
  register_test
    ~title:"a new branch records the signal one level lower"
    ~tags:["reorg"; "signal"]
  @@ fun protocol ->
  let* ({node; client; rollup_node; args; _} as setup) = setup protocol in
  let* execute_signal = prepare_signal client rollup_node in
  let* fork_level = Client.level client in
  let* diverge, reorg, _node2 = setup_reorg node client in
  let* () =
    diverge
      ~branch1:(fun client ->
        let* () = Client.bake_for_and_wait client in
        let*! () = execute_signal client in
        let* () = Client.bake_for_and_wait client in
        let* level = Client.level client in
        let* _ =
          Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level
        in
        unit)
      ~branch2:(fun client2 ->
        let*! () = execute_signal client2 in
        let* () = Client.bake_for_and_wait client2 in
        Client.bake_for_and_wait client2)
  in
  let stopped =
    Sc_rollup_node.check_error
      ~msg:(rex "Restart the node to evaluate block")
      rollup_node
  in
  let* _ = reorg () in
  let* () =
    Lwt.pick
      [
        stopped;
        (let* () = Lwt_unix.sleep 120. in
         Test.fail ~__LOC__ "The node did not stop above the new signal level");
      ]
  in
  let* () = Sc_rollup_node.run ~restart:true rollup_node rollup_address args in
  let* () = check_nds_store ~__LOC__ rollup_node in
  let* level = Client.level client in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level in
  let* _ =
    check_marker
      ~__LOC__
      ~block:(string_of_int (fork_level + 2))
      rollup_node
      true
  in
  let* observer = start_observer setup in
  check_same_state_hashes
    ~__LOC__
    ~from:(fork_level + 1)
    client
    rollup_node
    observer

(* A second Layer 1 node that stops following [node] until [catch_up]. *)
let frozen_l1_node node client =
  let nodes_args =
    Node.[Synchronisation_threshold 0; History_mode Archive; No_bootstrap_peers]
  in
  let* node2, client2 = Client.init_with_node ~nodes_args `Client () in
  let* () = Client.Admin.trust_address client ~peer:node2
  and* () = Client.Admin.trust_address client2 ~peer:node in
  let* () = Client.Admin.connect_address client ~peer:node2 in
  let* level = Node.get_level node in
  let* _ = Node.wait_for_level node2 level in
  let* identity2 = Node.wait_for_identity node2 in
  let* () = Client.Admin.kick_peer client ~peer:identity2 in
  let catch_up () =
    let* () = Client.Admin.connect_address client ~peer:node2 in
    let* level = Node.get_level node in
    let* _ = Node.wait_for_level node2 level in
    unit
  in
  return (node2, catch_up)

(* A restart against an endpoint behind the node keeps the dual backend. *)
let test_restart_on_endpoint_behind =
  register_test
    ~title:"a restart against an endpoint behind the node"
    ~tags:["activation"; "restart"]
  @@ fun protocol ->
  let* ({node; client; rollup_node; args; challenge_window; _} as setup) =
    setup protocol
  in
  let* _ = send_commands client rollup_node [Cmd.activate] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* node2, catch_up = frozen_l1_node node client in
  let* activation_level =
    enable_nds_signal ~challenge_window node client rollup_node
  in
  let* () = restart_across_activation client ~args [rollup_node] in
  let* _ = check_marker ~__LOC__ rollup_node true in
  let* () =
    Sc_rollup_node.run
      ~restart:true
      ~endpoint:(Client.string_of_endpoint ~hostname:true (Node node2))
      rollup_node
      rollup_address
      args
  in
  let* () = catch_up () in
  let* _ =
    send_commands client rollup_node [Cmd.nds_write "/dual/behind" "ok"]
  in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* observer = start_observer setup in
  check_same_state_hashes
    ~__LOC__
    ~from:(activation_level + 1)
    client
    rollup_node
    observer

(* The node processes the signal on branch A, follows branch B, then Layer 1
   goes back to branch A, whose signal block the node already processed. The
   signal of branch A counts again, so the node stops above its level. *)
let test_back_to_processed_signal_branch =
  register_test
    ~title:"Layer 1 returns to a processed branch that holds the signal"
    ~tags:["reorg"; "signal"]
  @@ fun protocol ->
  let* {node; client; rollup_node; args; _} = setup protocol in
  let* execute_signal = prepare_signal client rollup_node in
  let* diverge, _reorg, node2 = setup_reorg node client in
  let* signal_level = Client.level client in
  let signal_level = signal_level + 1 in
  let* () =
    diverge
      ~branch1:(fun client ->
        let*! () = execute_signal client in
        let* () = Client.bake_for_and_wait client in
        let* level = Client.level client in
        let* _ =
          Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level
        in
        let* signals = l1_signals node in
        Check.(
          (List.assoc_opt nds_signal signals = Some level)
            (option int)
            ~__LOC__
            ~error_msg:"Branch A records the signal at %L, expected %R") ;
        unit)
      ~branch2:(fun client2 -> Client.bake_for_and_wait client2)
  in
  (* Follow branch B, one block longer, without the signal. *)
  let* () = Sc_rollup_node.terminate rollup_node in
  let endpoint2 = Client.string_of_endpoint ~hostname:true (Node node2) in
  let* () =
    Sc_rollup_node.run
      ~restart:true
      ~endpoint:endpoint2
      rollup_node
      rollup_address
      args
  in
  let* level2 = Node.get_level node2 in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:60. rollup_node level2 in
  let* head2 = Node.RPC.call node2 @@ RPC.get_chain_block_hash () in
  let* l2_head =
    Sc_rollup_node.RPC.call rollup_node
    @@ Sc_rollup_rpc.get_global_block_hash ()
  in
  Check.(
    (JSON.as_string l2_head = head2)
      string
      ~__LOC__
      ~error_msg:"The node follows %L, expected the head %R of branch B") ;
  let* () = Sc_rollup_node.terminate rollup_node in
  (* Branch A grows above branch B. *)
  let* () = Client.bake_for_and_wait client in
  let* () = Client.bake_for_and_wait client in
  let* signals = l1_signals node in
  Check.(
    (List.assoc_opt nds_signal signals = Some signal_level)
      (option int)
      ~__LOC__
      ~error_msg:"Branch A records the signal at %L, expected %R") ;
  let* () =
    Sc_rollup_node.run
      ~restart:true
      ~wait_ready:false
      rollup_node
      rollup_address
      args
  in
  let stopped =
    Sc_rollup_node.check_error
      ~msg:(rex "Restart the node to evaluate block")
      rollup_node
  in
  let* () =
    Lwt.pick
      [
        stopped;
        (let* () = Lwt_unix.sleep 60. in
         let* l2_level =
           Sc_rollup_node.RPC.call rollup_node
           @@ Sc_rollup_rpc.get_global_block_level ()
         in
         Test.fail
           ~__LOC__
           "Back on branch A (signal at %d), the node did not stop above the \
            signal; it processed up to level %d"
           signal_level
           (JSON.as_int l2_level));
      ]
  in
  unit

(* When Layer 1 removes a block that wrote to the NDS, the node restores the
   registry of the common ancestor from its marker. Then it replays the new
   branch. The two storages agree on the value of the winning branch. *)
let test_nds_follows_reorg =
  register_test
    ~title:"the NDS follows a Layer 1 reorganization"
    ~tags:["reorg"]
  @@ fun protocol ->
  let* ({client; node; rollup_node; _} as setup) = setup protocol in
  let* activation_level = activate_nds setup in
  let* _ = send_commands client rollup_node Cmd.[write "/dual/k1" "before"] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* marker_before = check_marker ~__LOC__ rollup_node true in
  let* diverge, reorg, _node2 = setup_reorg node client in
  let write_on client value =
    send_text_messages
      ~input_format:`Hex
      ~src:Constant.bootstrap2.alias
      client
      [hex_encode (Cmd.write "/dual/k1" value)]
  in
  let* () =
    diverge
      ~branch1:(fun client ->
        let* () = write_on client "branch-a" in
        let* level = Client.level client in
        let* _ =
          Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level
        in
        unit)
      ~branch2:(fun client2 -> write_on client2 "branch-b")
  in
  let* () = check_durable ~__LOC__ rollup_node "/dual/k1" (Some "branch-a") in
  let* marker_branch_a = check_marker ~__LOC__ rollup_node true in
  let* level = reorg () in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. rollup_node level in
  let* () = check_durable ~__LOC__ rollup_node "/dual/k1" (Some "branch-b") in
  let* marker_branch_b = check_marker ~__LOC__ rollup_node true in
  Check.(
    (marker_branch_b <> marker_branch_a)
      (option string)
      ~__LOC__
      ~error_msg:
        "After the reorganization the marker is still the dropped branch's %L") ;
  Check.(
    (marker_branch_b <> marker_before)
      (option string)
      ~__LOC__
      ~error_msg:
        "After the reorganization the marker is back to the ancestor's %L") ;
  (* The write of the winning branch is in both storages. *)
  let* _ = send_commands client rollup_node Cmd.[check "/dual/k1"] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  (* A node that never saw the dropped branch agrees on every block. *)
  let* observer = start_observer setup in
  check_same_state_hashes
    ~__LOC__
    ~from:(activation_level + 1)
    client
    rollup_node
    observer

(* The disputed commitment contains the activation block and the cheat
   block of the loser. Thus the dissection of the honest node includes the
   change from an [Inactive] to an [Active] NDS. Both nodes start before the
   signal and cross the activation level together. *)
let test_refutation_across_activation =
  register_test
    ~title:"a refutation game across the activation boundary"
    ~tags:["refutation"; "proof"; "boundary"]
  @@ fun protocol ->
  let* {client; node; rollup_node; args; preimages_dir; challenge_window} =
    setup ~timeout:500 protocol
  in
  let send = send_commands ~src:Constant.bootstrap4.alias client in
  (* A commitment covers [commitment_period] levels, counted from the genesis
     of the rollup. If Layer 1 records the signal at a commitment level, the
     next two blocks (the activation block and the cheat block) are in one
     commitment. *)
  let* genesis =
    Client.RPC.call client
    @@ RPC.get_chain_block_context_smart_rollups_smart_rollup_genesis_info
         rollup_address
  in
  let genesis_level = JSON.(genesis |-> "level" |> as_int) in
  let* level = Client.level client in
  let rec align level =
    if (level - genesis_level) mod commitment_period = 0 then level
    else align (level + 1)
  in
  let activation_level =
    align (level + (2 * (commitment_period + challenge_window)) + 6)
  in
  let cheat_level = activation_level + 2 in
  let loser =
    Sc_rollup_node.create
      Operator
      node
      ~base_dir:(Client.base_dir client)
      ~kind
      ~default_operator:Constant.bootstrap2.alias
      ~name:"loser"
      ~loser_mode:(sf "%d 3 10_000_000" cheat_level)
      ~allow_degraded:true
  in
  let* () =
    Process.run
      "cp"
      [
        "-R"; preimages_dir; Filename.concat (Sc_rollup_node.data_dir loser) kind;
      ]
  in
  let* () = Sc_rollup_node.run loser rollup_address args in
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. loser level in
  let* _ = send rollup_node [Cmd.activate] in
  let* () = check_outcome ~__LOC__ rollup_node "ok" in
  let* recorded_level =
    enable_nds_signal
      ~execute_at:activation_level
      ~src:Constant.bootstrap4.alias
      ~challenge_window
      node
      client
      rollup_node
  in
  Check.(
    (recorded_level = activation_level)
      int
      ~__LOC__
      ~error_msg:"Layer 1 recorded the signal at %L, expected %R") ;
  let* () = restart_across_activation client ~args [rollup_node; loser] in
  let* _ = check_marker ~__LOC__ rollup_node true in
  let* level = send rollup_node Cmd.[write "/dual/k1" "v1"] in
  Check.(
    (level = cheat_level)
      int
      ~__LOC__
      ~error_msg:"The cheat block is at level %L, expected %R") ;
  let* _ = Sc_rollup_node.wait_for_level ~timeout:300. loser level in
  let* game, proofs = play_game_to_the_end ~__LOC__ client node rollup_node in
  Check.(
    (JSON.(game |-> "inbox_level" |> as_int) = cheat_level)
      int
      ~__LOC__
      ~error_msg:"The disputed commitment is for inbox level %L, expected %R") ;
  check_refutation_outcome ~__LOC__ ~nds:true client proofs

let register ~protocols =
  test_dual_writes_stay_coherent protocols ;
  test_restart_needs_no_signals_read protocols ;
  test_first_start_needs_signals_read protocols ;
  test_rollup_originated_after_signal protocols ;
  test_snapshot_import_checks_signal protocols ;
  test_snapshot_export_checks_last_committed_context protocols ;
  test_signal_block_replaced protocols ;
  test_restart_on_replaced_head protocols ;
  test_replaced_genesis_keeps_signal protocols ;
  test_signal_recorded_lower_on_new_branch protocols ;
  test_back_to_processed_signal_branch protocols ;
  test_restart_on_endpoint_behind protocols ;
  test_fresh_node_syncs_activated_rollup protocols ;
  test_nds_follows_reorg protocols ;
  test_dual_proof_wins_refutation protocols ;
  test_irmin_only_proof_wins_refutation protocols ;
  test_refutation_across_activation protocols ;
  test_registry_copies_per_block protocols
