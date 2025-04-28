(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

let candidate_gc_level (node_ctxt : _ Node_context.t) =
  let open Lwt_result_syntax in
  let* history_mode = Node_context.get_history_mode node_ctxt in
  match history_mode with
  | Archive ->
      (* Never call GC in archive mode *)
      return_none
  | Full ->
      (* GC up to LCC in full mode *)
      let+ lcc = Node_context.last_seen_lcc node_ctxt in
      Some lcc.level

let run ?(wait_finished = false) ?(force = false)
    (module Interpreter : Interpreter_process.IMPL) ~(level : int32) =
  let open Lwt_result_syntax in
  let node_ctxt = Interpreter.node_ctxt in
  (* [gc_level] is the level corresponding to the hash on which GC will be
     called. *)
  let* gc_level = candidate_gc_level node_ctxt in
  let* last_gc_target = Node_context.last_successful_gc_target node_ctxt in
  let frequency =
    match node_ctxt.config.gc_parameters.frequency_in_blocks with
    | Some f -> f
    | None -> Int32.of_int (Node_context.splitting_period node_ctxt)
  in
  match gc_level with
  | None -> return_unit
  | Some gc_level when force || Int32.(sub gc_level last_gc_target >= frequency)
    ->
      let* gc_finished = Interpreter.is_finished_context_gc () in
      if not gc_finished then return_unit
      else
        let* hash = Node_context.hash_of_level node_ctxt gc_level in
        let* context = Node_context.get_context_hash node_ctxt hash in
        let start_timestamp = Time.System.now () in
        let* gc_lockfile =
          Lwt_lock_file.lock
            ~when_locked:`Block
            ~filename:
              (Node_context.gc_lockfile_path ~data_dir:node_ctxt.data_dir)
        in
        let*! () = Event.calling_gc ~gc_level ~head_level:level in
        let*! () =
          Node_context.save_gc_info node_ctxt `Started ~at_level:level ~gc_level
        in
        Metrics.wrap (fun () -> Metrics.GC.set_oldest_available_level gc_level) ;
        (* Start both node and context gc asynchronously *)
        let* () = Interpreter.context_gc context in
        let store_gc_promise =
          Node_context.store_gc node_ctxt ~level:gc_level
        in
        let gc_waiter () =
          let open Lwt_syntax in
          Lwt.finalize
            (fun () ->
              (* TODO: https://gitlab.com/tezos/tezos/-/merge_requests/17754
                 wait_gc_completion must happen in the external
                 interpreter. *)
              let* () = Context.wait_gc_completion node_ctxt.context
              and* (_ : unit tzresult) = store_gc_promise in
              Metrics.wrap (fun () ->
                  let stop_timestamp = Time.System.now () in
                  Metrics.GC.set_process_time
                  @@ Ptime.diff stop_timestamp start_timestamp) ;
              let*! () =
                Node_context.save_gc_info
                  node_ctxt
                  `Successful
                  ~at_level:level
                  ~gc_level
              in
              Event.gc_finished ~gc_level ~head_level:level)
            (fun () -> Lwt_lock_file.unlock gc_lockfile)
        in
        if wait_finished then
          let*! () = gc_waiter () in
          return_unit
        else (
          Lwt.dont_wait gc_waiter (fun _exn -> ()) ;
          return_unit)
  | _ -> return_unit
