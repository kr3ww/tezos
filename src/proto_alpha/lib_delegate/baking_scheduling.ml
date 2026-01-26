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

open Protocol.Alpha_context
open Baking_automaton
open Baking_state
open Baking_state_types
module Events = Baking_events.Scheduling

(** Performs a baker sanity check independently of the connected node.

    This sanity check consists in verifying that the necessary files are properly
    located, configured etc *)
let perform_sanity_check cctxt ~chain_id =
  let open Lwt_result_syntax in
  let open Baking_errors in
  let prefix_base_dir f = Filename.Infix.(cctxt#get_base_dir // f) in
  let stateful_location =
    Baking_files.resolve_location ~chain_id `Stateful_nonce
  in
  let* _ =
    Baking_nonces.load cctxt ~stateful_location
    |> trace
         (Cannot_load_local_file
            (prefix_base_dir (Baking_files.filename stateful_location) ^ "s"))
  in
  let highwatermarks_location =
    Baking_files.resolve_location ~chain_id `Highwatermarks
  in
  let* _ =
    Baking_highwatermarks.load cctxt highwatermarks_location
    |> trace
         (Cannot_load_local_file
            (prefix_base_dir (Baking_files.filename highwatermarks_location)
            ^ "s"))
  in
  let state_location = Baking_files.resolve_location ~chain_id `State in
  let* _ =
    Baking_state.load_attestable_data cctxt state_location
    |> trace
         (Cannot_load_local_file
            (prefix_base_dir (Baking_files.filename state_location)))
  in
  return_unit

let create_round_durations constants =
  let first_round_duration =
    constants.Constants.parametric.minimal_block_delay
  in
  let delay_increment_per_round =
    constants.parametric.delay_increment_per_round
  in
  Environment.wrap_tzresult
    (Round.Durations.create ~first_round_duration ~delay_increment_per_round)

let register_dal_profiles cctxt dal_node_rpc_ctxt dal_attestable_slots_worker
    delegates =
  let open Lwt_result_syntax in
  let*! delegates = List.map_s (try_resolve_consensus_keys cctxt) delegates in
  let register dal_ctxt =
    let* profiles = Node_rpc.get_dal_profiles dal_ctxt in
    let warn =
      Events.emit Baking_events.Scheduling.dal_node_no_attester_profile
    in
    let*! () =
      match profiles with
      | Tezos_dal_node_services.Types.Bootstrap -> warn ()
      | Controller controller_profile ->
          let attesters =
            Tezos_dal_node_services.Controller_profiles.attesters
              controller_profile
          in
          if Tezos_crypto.Signature.Public_key_hash.Set.is_empty attesters then
            warn ()
          else Lwt.return_unit
    in
    let* () = Node_rpc.register_dal_profiles dal_ctxt delegates in
    let delegate_ids = List.map Delegate_id.of_pkh delegates in
    let*! () =
      (* This is the earliest moment we know the final attesters and we have a live DAL RPC. *)
      Dal_attestable_slots_worker.update_streams_subscriptions
        dal_attestable_slots_worker
        dal_ctxt
        ~delegate_ids
    in
    return_unit
  in
  Option.iter_es
    (fun dal_ctxt ->
      retry
        cctxt
        ~max_delay:2.
        ~delay:1.
        ~factor:2.
        ~msg:(fun _errs ->
          "Failed to register profiles, DAL node is not reachable. ")
        (fun () -> register dal_ctxt)
        ())
    dal_node_rpc_ctxt

(* Returns a new cctxt where the RPC endpoints has been set to follow the given [uri] *)
let switch_node_endpoint cctxt uri =
  let rpc_config =
    {
      Tezos_rpc_http_client_unix.RPC_client_unix.default_config with
      endpoint = uri;
    }
  in
  let rpc_ctxt =
    new Tezos_rpc_http_client_unix.RPC_client_unix.http_ctxt
      rpc_config
      Tezos_rpc_http.Media_type.all_media_types
  in
  object
    inherit
      Protocol_client_context.wrap_full_with_new_rpc
        (cctxt :> Client_context.full)
        rpc_ctxt
  end

let create_initial_global_state cctxt ?dal_node_rpc_ctxt ~constants ~chain
    ~dal_attestable_slots_worker config delegates =
  let open Lwt_result_syntax in
  let* chain_id = Node_rpc.chain_id cctxt ~chain in
  let*? round_durations = create_round_durations constants in
  let cache = Baking_state.create_cache () in
  let global_state =
    {
      chain_id;
      config;
      round_durations;
      dal_attestable_slots_worker;
      forge_worker_hooks =
        {
          push_request = (fun _ -> assert false);
          get_forge_event_stream = (fun _ -> assert false);
          cancel_all_pending_tasks = (fun _ -> assert false);
        };
      delegates;
      cache;
      dal_node_rpc_ctxt;
    }
  in
  (* Trick to provide the global state to the forge worker without
     introducing a circular dependency. *)
  let* forge_worker = Forge_worker.start global_state in
  global_state.forge_worker_hooks <-
    {
      push_request = Forge_worker.push_request forge_worker;
      get_forge_event_stream =
        (fun () -> Forge_worker.get_event_stream forge_worker);
      cancel_all_pending_tasks =
        (fun () -> Forge_worker.cancel_all_pending_tasks forge_worker);
    } ;
  return global_state

let initialize_automaton ?canceler ?(synchronize = true) ~constants ~chain
    ~cache ~chain_id global_state config delegates round_durations cctxt =
  let open Lwt_result_syntax in
  let* automaton_state =
    create_initial_automaton_state
      ?canceler
      ~constants
      ~chain
      ~chain_id
      config
      cctxt
  in
  let* heads_stream, _ = Node_rpc.monitor_heads cctxt ~cache ~chain () in
  let* latest_proposal =
    let*! head_opt = Lwt_stream.get heads_stream in
    match head_opt with
    | Some head -> return head
    | None -> failwith "monitor_heads stream unexpectedly ended."
  in
  let* level_state =
    let current_level = latest_proposal.block.shell.level in
    let elected_block =
      if Baking_state.is_first_block_in_protocol latest_proposal then
        (* If the last block is a protocol transition, we admit it as a
         final block *)
        Some {proposal = latest_proposal; attestation_qc = []}
      else None
    in
    let* delegate_infos =
      Baking_state.compute_delegate_infos
        cctxt
        delegates
        ~level:current_level
        ~chain
    in
    let* next_level_delegate_infos =
      Baking_state.compute_delegate_infos
        cctxt
        delegates
        ~level:(Int32.succ current_level)
        ~chain
    in
    return
      {
        current_level;
        latest_proposal;
        is_latest_proposal_applied =
          true (* this proposal is expected to be the current head *);
        locked_round = None;
        attestable_payload = None;
        elected_block;
        delegate_infos;
        next_level_delegate_infos;
        next_level_latest_forge_request = None;
      }
  in
  let* round_state =
    if synchronize then
      let*? current_round =
        Baking_actions.compute_round latest_proposal round_durations
      in
      return
        {
          current_round;
          current_phase = Idle;
          delayed_quorum = None;
          early_attestations = [];
          awaiting_unlocking_pqc = false;
        }
    else
      return
        {
          Baking_state.current_round = Round.zero;
          current_phase = Idle;
          delayed_quorum = None;
          early_attestations = [];
          awaiting_unlocking_pqc = false;
        }
  in
  let loop_state =
    let get_valid_blocks_stream =
      let*! vbs = Node_rpc.monitor_valid_proposals cctxt ~cache ~chain () in
      match vbs with
      | Error _ -> Stdlib.failwith "Failed to get the validated blocks stream"
      | Ok (vbs, _) -> Lwt.return vbs
    in
    (* TODO: this is a bug as all automatons consume the same stream concurrently *)
    let forge_event_stream =
      global_state.forge_worker_hooks.get_forge_event_stream ()
    in
    create_loop_state
      ~get_valid_blocks_stream
      ~forge_event_stream
      ~heads_stream
      automaton_state.operation_worker
  in
  return (automaton_state, level_state, round_state, loop_state)

module Supervisor = struct
  let run ~delay_between_restarts ~run_automaton cctxts =
    let open Lwt_syntax in
    let rec loop running_automatons pending_promises =
      (* waits until one (or many) [pending_promises] gets fulfilled *)
      let* fulfilled_promises, pending_promises =
        Lwt.nchoose_split pending_promises
      in
      (* handle fulfilled promises *)
      let running_automatons, pending_promises =
        List.fold_left
          (fun (running_automatons, pending_promises) fulfilled_promise ->
            match fulfilled_promise with
            | `Start cctxt ->
                let promise =
                  (* promise that resolves to (`Crash cctxt)
                     when [run_automaton cctxt] resumes *)
                  let* res = run_automaton cctxt in
                  return (`Crash (cctxt, res))
                in
                (succ running_automatons, promise :: pending_promises)
            | `Crash (cctxt, _res) ->
                let promise =
                  (* promise that resolves to (`Start cctxt)
                     after [delay_between_restarts] seconds *)
                  let* () = Lwt_unix.sleep delay_between_restarts in
                  return (`Start cctxt)
                in
                (pred running_automatons, promise :: pending_promises))
          (running_automatons, pending_promises)
          fulfilled_promises
      in
      (* We deliberately shutdown the baker when all automatons are
         simultaneously waiting for a restart. This is done in order to escalate
         the situation and draw attention to it. *)
      if running_automatons <= 0 then Lwt_exit.exit_and_raise 0
      else loop running_automatons pending_promises
    in
    loop 0 (List.map (fun cctxt -> return (`Start cctxt)) cctxts)
end

let run (cctxt : Protocol_client_context.full) ?dal_node_rpc_ctxt ?canceler
    ?(stop_on_event = fun _ -> false)
    ?(on_error = fun _ -> Lwt_result_syntax.return_unit) ?constants ~chain
    (config : Baking_configuration.t) delegates =
  let open Lwt_result_syntax in
  let*! () = Events.(emit Baking_events.Launch.keys_used delegates) in
  let* chain_id = Node_rpc.chain_id cctxt ~chain in
  let*! () = Events.emit Node_rpc_events.chain_id chain_id in
  (* Can be done with a single context as it only checks the baker's base-dir *)
  let* () = perform_sanity_check cctxt ~chain_id in
  (* These should be equal amongst all automatons *)
  let* constants =
    match constants with
    | Some c -> return c
    | None -> Node_rpc.constants cctxt ~chain:(`Hash chain_id) ~block:(`Head 0)
  in
  let cache = Baking_cache.Block_cache.create 10 in
  (* Worker shared amongst all automatons *)
  let dal_attestable_slots_worker =
    Dal_attestable_slots_worker.create
      ~attestation_lag:constants.parametric.dal.attestation_lag
      ~attestation_lags:constants.parametric.dal.attestation_lags
      ~number_of_slots:constants.parametric.dal.number_of_slots
  in
  Option.iter
    (fun canceler ->
      Lwt_canceler.on_cancel canceler (fun () ->
          let*! _ =
            Dal_attestable_slots_worker.shutdown_worker
              dal_attestable_slots_worker
          in
          Lwt.return_unit))
    canceler ;
  let _ =
    register_dal_profiles
      cctxt
      dal_node_rpc_ctxt
      dal_attestable_slots_worker
      delegates
  in
  (* WIP NOTE: the revelation workers depends on a block stream.
   We can either give it any block stream or give him a multiplexed stream that
   gives you the latest (according to fitness) head *)
  (*
  let cloned_block_stream =
    Lwt_stream.clone heads_stream
  in
  let*! revelation_worker_canceler =
    Baking_nonces.start_revelation_worker
      cctxt
      global_state.config.nonce
      global_state.chain_id
      constants
      cloned_block_stream
  in
  Option.iter
    (fun canceler ->
      Lwt_canceler.on_cancel canceler (fun () ->
          let*! _ = Lwt_canceler.cancel revelation_worker_canceler in
          Lwt.return_unit))
    canceler ;
*)
  (* TODO: Should be renamed *)
  (*
  let get_valid_blocks_stream =
    let*! vbs = Node_rpc.monitor_valid_proposals cctxt ~cache ~chain () in
    match vbs with
    | Error _ -> Stdlib.failwith "Failed to get the validated blocks stream"
    | Ok (vbs, _) -> Lwt.return vbs
  in
  let forge_event_stream =
    global_state.forge_worker_hooks.get_forge_event_stream ()
  in
  let loop_state =
    create_loop_state
      ~get_valid_blocks_stream
      ~forge_event_stream
      ~heads_stream
      initial_state.automaton_state.operation_worker
  in
*)
  let* global_state =
    create_initial_global_state
      cctxt
      ?dal_node_rpc_ctxt
      ~constants
      ~chain
      ~dal_attestable_slots_worker
      config
      delegates
  in
  let*? round_durations = create_round_durations constants in
  let on_error err =
    let*! () = Events.(emit error_while_baking err) in
    (* TODO: https://gitlab.com/tezos/tezos/-/issues/7393
       retry a bounded number of time *)
    (* let retries = config.Baking_configuration.retries_on_failure in *)
    on_error err
  in
  (* profiler_section is defined here because ocamlformat and ppx mix badly here *)
  (*
  let[@warning "-26"] profiler_section = New_valid_proposal current_proposal in
  () [@profiler.stop] ;
  () [@profiler.overwrite Profiler.reset_block_section (profiler_section, [])] ;
*)
  (* Additional nodes connected to the baker *)
  let extra_cctxts : Protocol_client_context.full list =
    List.map (switch_node_endpoint cctxt) config.extra_nodes
  in
  let run_automaton cctxt =
    let* automaton_state, level_state, round_state, loop_state =
      initialize_automaton
        ?canceler
        ~constants
        ~chain
        ~cache
        ~chain_id
        global_state
        config
        delegates
        round_durations
        cctxt
    in
    let initial_state =
      {global_state; automaton_state; level_state; round_state}
    in
    let*? initial_event = compute_bootstrap_event initial_state in
    automaton_loop
      ~stop_on_event
      ~config
      ~on_error
      loop_state
      initial_state
      initial_event
  in
  protect
    ~on_error:(fun err ->
      let*! _ = Option.iter_es Lwt_canceler.cancel canceler in
      Lwt.return_error err)
    (fun () ->
      let*! _ =
        Supervisor.run
          ~delay_between_restarts:5.
          ~run_automaton
          (cctxt :: extra_cctxts)
      in
      return_unit)
