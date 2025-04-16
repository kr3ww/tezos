(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

type simple_kind = Internal_process | External_process

module type IMPL = sig
  val close : unit -> unit Lwt.t

  val restart : unit -> unit tzresult Lwt.t

  val kind : simple_kind

  val node_ctxt :
    < context : Store_sigs.ro ; store : Store_sigs.rw > Node_context.t

  val process_block :
    (module Protocol_plugin_sig.PARTIAL) ->
    predecessor:Layer1.head ->
    Layer1.head ->
    Inbox.t * string list ->
    (Context.ro * Smart_rollup_context_hash.t * int * int64 * Z.t) tzresult
    Lwt.t

  val context_gc : Smart_rollup_context_hash.t -> unit tzresult Lwt.t

  val cancel_context_gc : unit -> bool tzresult Lwt.t

  val is_finished_context_gc : unit -> bool tzresult Lwt.t

  val wait_context_gc_terminated : unit -> unit Lwt.t

  val split_context : unit -> unit tzresult Lwt.t

  val produce_serialized_output_proof :
    (module Pvm_plugin_sig.S) ->
    Smart_rollup_context_hash.t ->
    Context.pvmstate ->
    outbox_level:int32 ->
    message_index:int ->
    string tzresult Lwt.t

  val reconfigure_event_logging : Internal_event_config.t -> unit tzresult Lwt.t

  module Refutation : sig
    val init_and_play :
      self:Signature.public_key_hash ->
      conflict:Game.conflict ->
      game:Game.t option ->
      level:int32 ->
      unit tzresult Lwt.t

    val play :
      Signature.public_key_hash -> Game.t -> level:int32 -> unit tzresult Lwt.t

    val shutdown : Signature.public_key_hash -> unit tzresult Lwt.t

    val current_games : unit -> Signature.public_key_hash list tzresult Lwt.t
  end
end

module Internal_interpreter_process (N : sig
  val node_ctxt : Node_context.rw
end) : IMPL = struct
  include N

  let close _ = Lwt.return_unit

  let restart _ = Lwt_result_syntax.return_unit

  let kind = Internal_process

  let process_block (module Plugin : Protocol_plugin_sig.PARTIAL) ~predecessor
      block inbox_messages =
    let open Lwt_result_syntax in
    let* ctxt = Node_context.context_of_head node_ctxt predecessor in
    let* ctxt, num_messages, num_ticks, initial_tick =
      Interpreter.process_head
        (module Plugin)
        node_ctxt
        ctxt
        ~predecessor
        block
        inbox_messages
    in
    let*! context_hash = Context.commit ctxt in
    return
      ( Context.readonly ctxt,
        context_hash,
        num_messages,
        num_ticks,
        initial_tick )

  let context_gc hash =
    Context.gc node_ctxt.Node_context.context hash |> Lwt_result.ok

  let cancel_context_gc () =
    Context.cancel_gc node_ctxt.context |> Lwt_result.return

  let is_finished_context_gc () =
    Context.is_gc_finished node_ctxt.context |> Lwt_result.return

  let split_context _ctxt =
    Context.split node_ctxt.Node_context.context ;
    Lwt_result_syntax.return_unit

  let wait_context_gc_terminated () =
    Context.wait_gc_completion node_ctxt.context

  let produce_serialized_output_proof (module Pvm : Pvm_plugin_sig.S)
      _context_hash state ~outbox_level ~message_index =
    Pvm.produce_serialized_output_proof
      node_ctxt
      state
      ~outbox_level
      ~message_index

  let reconfigure_event_logging _ = Lwt_result_syntax.return_unit

  module Refutation = struct
    let init_and_play ~self ~conflict ~game ~level =
      Refutation_player.init_and_play
        Inject
        node_ctxt
        ~self
        ~conflict
        ~game
        ~level

    let play opponent game ~level =
      Refutation_player.play Inject opponent game ~level |> Lwt_result.ok

    let shutdown opponent = Refutation_player.shutdown opponent |> Lwt_result.ok

    let current_games () =
      Refutation_player.current_games () |> Lwt_result.return
  end

  let node_ctxt = Node_context.readonly_context node_ctxt
end

module Events = struct
  include Internal_event.Simple

  let section = ["smart_rollup_node"; "external_interpreter"]

  let started =
    emit
    @@ declare_1
         ~section
         ~name:"external_interpreter_started"
         ~msg:"Started external interpreter with PID {pid}"
         ~level:Notice
         ("pid", Data_encoding.int31)

  let closing =
    emit
    @@ declare_0
         ~section
         ~name:"external_interpreter_closing"
         ~msg:"Closing external interpreter"
         ~level:Notice
         ()

  let restarting =
    emit
    @@ declare_0
         ~section
         ~name:"external_interpreter_restarting"
         ~msg:"Restarting external interpreter"
         ~level:Notice
         ()

  let resource_encoding =
    let open Data_encoding in
    union
      [
        case
          (Tag 0)
          ~title:"executions"
          (obj1 (req "executions" int31))
          (function `Executions v -> Some v | _ -> None)
          (fun v -> `Executions v);
        case
          (Tag 1)
          ~title:"memory"
          (obj1 (req "memory" Configuration.memory_limit_encoding))
          (function `Memory m -> Some m | _ -> None)
          (fun m -> `Memory m);
      ]

  let pp_resource ppf = function
    | `Executions v -> Format.pp_print_int ppf v
    | `Memory m ->
        Format.pp_print_string ppf (Configuration.string_of_memory_limit m)

  let exceeded =
    emit
    @@ declare_3
         ~section
         ~name:"external_interpreter_exceeded_resource"
         ~msg:
           "External interpreter consumed {consumed} {resource} out of {limit}"
         ~level:Warning
         ( "resource",
           Data_encoding.string_enum
             [("executions", `Executions); ("memory", `Memory)] )
         ("consumed", resource_encoding)
         ("limit", resource_encoding)
         ~pp2:pp_resource
         ~pp3:pp_resource
end

module External =
  Tezos_base_unix.External_process.Make (External_interpreter.Parameters)

module External_interpreter_process (N : sig
  val interpreter : External.t

  val node_ctxt :
    < context : Store_sigs.ro ; store : Store_sigs.rw > Node_context.t

  val gc_terminated_dropbox : unit Lwt_dropbox.t
end) =
struct
  include N
  include External

  let close () =
    let open Lwt_syntax in
    let* () = Events.closing () in
    close interpreter

  let executions_counter = ref 0

  let restart () =
    let open Lwt_syntax in
    let* () = Events.restarting () in
    executions_counter := 0 ;
    restart_hypervisee interpreter

  let kind = External_process

  let runs_without_error cmd =
    let open Lwt_syntax in
    let+ status = Lwt_process.with_process_full cmd (fun pc -> pc#status) in
    match status with Unix.WEXITED 0 -> true | _ -> false

  let ps_cmd pid = ("ps", [|"ps"; "-p"; string_of_int pid; "-o"; "rss=,%mem="|])

  let monitor_memory = runs_without_error @@ ps_cmd (Unix.getpid ())

  let check_ok_monitor_memory =
    let open Lwt_result_syntax in
    let*! monitor_memory in
    match node_ctxt.config.external_interpreter.max_memory with
    | (Limit _ | Percent _) as max when not monitor_memory ->
        failwith
          "Cannot monitor memory of external interpreter with ps but \
           configured with a limit of %s"
          (Configuration.string_of_memory_limit max)
    | _ -> return_unit

  let last_ps = ref (Unix.time ())

  let get_mem pid =
    let open Lwt_syntax in
    let* monitor_memory in
    if not monitor_memory then return_none
    else
      let now = Unix.time () in
      if now -. !last_ps < 2. then return_none
      else
        Lwt.catch
          (fun () ->
            last_ps := now ;
            Lwt_process.with_process_in ~env:[|"LC_ALL=C"|] (ps_cmd pid)
            @@ fun pc ->
            let+ s = Lwt_io.read_line pc#stdout in
            match String.split_no_empty ' ' s with
            | [res; pmem] ->
                Some (float_of_string res *. 1024., float_of_string pmem)
            | _ -> None)
          (function _exn -> return_none)

  let limit_resources f =
    let open Lwt_result_syntax in
    incr executions_counter ;
    let* res = f () in
    let* exceeded =
      match node_ctxt.config.external_interpreter.max_executions with
      | Some max when !executions_counter >= max ->
          let*! () =
            Events.exceeded
              (`Executions, `Executions !executions_counter, `Executions max)
          in
          return_true
      | _ -> (
          match node_ctxt.config.external_interpreter.max_memory with
          | Unlimited -> return_false
          | (Limit _ | Percent _) as max -> (
              let*! mem = get_mem (External.pid interpreter) in
              match mem with
              | None -> return_false
              | Some (rss, pmem) -> (
                  match max with
                  | Limit l when rss > l ->
                      let*! () =
                        Events.exceeded
                          (`Memory, `Memory (Limit rss), `Memory max)
                      in
                      return_true
                  | Percent p when pmem > p ->
                      let*! () =
                        Events.exceeded
                          (`Memory, `Memory (Percent pmem), `Memory max)
                      in
                      return_true
                  | _ -> return_false)))
    in
    let* () = when_ exceeded restart in
    return res

  let process_block (module Plugin : Protocol_plugin_sig.PARTIAL) ~predecessor
      block (inbox, messages) =
    let open Lwt_result_syntax in
    limit_resources @@ fun () ->
    let request =
      External_interpreter.Parameters.Interpret_block_messages
        {protocol = Plugin.protocol; predecessor; block; inbox; messages}
    in
    let* (context_hash, num_messages, num_ticks, initial_tick), _ =
      send_request interpreter request
    in
    let*! ctxt = Context.checkout node_ctxt.context context_hash in
    let* ctxt =
      match ctxt with
      | None ->
          tzfail
            (Rollup_node_errors.Cannot_checkout_context
               (block.hash, Some context_hash))
      | Some ctxt -> return ctxt
    in
    return (ctxt, context_hash, num_messages, num_ticks, initial_tick)

  let context_gc hash =
    let open Lwt_result_syntax in
    let request = External_interpreter.Parameters.Context_gc hash in
    let* (), _ = send_request interpreter request in
    return_unit

  let cancel_context_gc () =
    let open Lwt_result_syntax in
    let request = External_interpreter.Parameters.Cancel_context_gc in
    let* cancelled, _ = send_request interpreter request in
    return cancelled

  let is_finished_context_gc () =
    let open Lwt_result_syntax in
    let request = External_interpreter.Parameters.Is_finished_context_gc in
    let* finished, _ = send_request interpreter request in
    return finished

  let wait_context_gc_terminated () = Lwt_dropbox.take gc_terminated_dropbox

  let split_context () =
    let open Lwt_result_syntax in
    let request = External_interpreter.Parameters.Split_context in
    let* (), _ = send_request interpreter request in
    return_unit

  let produce_serialized_output_proof (module Pvm : Pvm_plugin_sig.S)
      context_hash _state ~outbox_level ~message_index =
    let open Lwt_result_syntax in
    limit_resources @@ fun () ->
    let request =
      External_interpreter.Parameters.Produce_serialized_output_proof
        {protocol = Pvm.protocol; context_hash; outbox_level; message_index}
    in
    let* res, _ = send_request interpreter request in
    return res

  let reconfigure_event_logging config =
    let open Lwt_result_syntax in
    let* (), _report =
      send_request
        interpreter
        (External_interpreter.Parameters.Reconfigure_event_logging config)
    in
    return_unit

  module Refutation = struct
    let init_and_play ~self ~conflict ~game ~level =
      let open Lwt_result_syntax in
      let request =
        External_interpreter.Parameters.Refutation_init_and_play
          {self; conflict; game; level}
      in
      let* op, _ = send_request interpreter request in
      match op with
      | None -> return_unit
      | Some op ->
          let* _hash = Injector.add_pending_operation op in
          return_unit

    let play opponent game ~level =
      let open Lwt_result_syntax in
      limit_resources @@ fun () ->
      let request =
        External_interpreter.Parameters.Refutation_play {opponent; game; level}
      in
      let* op, _ = send_request interpreter request in
      match op with
      | None -> return_unit
      | Some op ->
          let* _hash = Injector.add_pending_operation op in
          return_unit

    let shutdown opponent =
      let open Lwt_result_syntax in
      let request =
        External_interpreter.Parameters.Refutation_shutdown opponent
      in
      let* res, _ = send_request interpreter request in
      return res

    let current_games () =
      let open Lwt_result_syntax in
      let request = External_interpreter.Parameters.Refutation_current_games in
      let* res, _ = send_request interpreter request in
      return res
  end

  let node_ctxt = Node_context.readonly_context node_ctxt
end

type t = (module IMPL)

let mk_internal node_ctxt =
  (module Internal_interpreter_process (struct
    let node_ctxt = node_ctxt
  end) : IMPL)

let start_external node_ctxt parameters =
  let open Lwt_result_syntax in
  let gc_terminated_dropbox : unit Lwt_dropbox.t = Lwt_dropbox.create () in
  let notification_handler = function
    | External_interpreter.Parameters.Context_gc_terminated ->
        Lwt_dropbox.put gc_terminated_dropbox () ;
        Lwt.return_unit
  in
  let* interpreter =
    External.init
      parameters
      ~process_path:Sys.executable_name
      ~notification_handler
  in
  let*! () = Events.started (External.pid interpreter) in
  let module Interpreter = External_interpreter_process (struct
    let interpreter = interpreter

    let node_ctxt = node_ctxt

    let gc_terminated_dropbox = gc_terminated_dropbox
  end) in
  let* () = Interpreter.check_ok_monitor_memory in
  return (module Interpreter : IMPL)

let init interpreter_kind (cctxt : #Client_context.full) ~data_dir
    ~irmin_cache_size ?log_kernel_debug_file ?last_whitelist_update l1_ctxt
    genesis_info ~lcc ~lpc kind current_protocol config =
  let open Lwt_result_syntax in
  match interpreter_kind with
  | Internal_process ->
      let* node_ctxt =
        Node_context_loader.init
          cctxt
          ~data_dir
          ~irmin_cache_size
          ?log_kernel_debug_file
          ~store_access:Read_write
          ~context_access:Read_write
          l1_ctxt
          genesis_info
          ~lcc
          ~lpc
          ?last_whitelist_update
          kind
          current_protocol
          config
      in
      return (mk_internal node_ctxt)
  | External_process ->
      let* node_ctxt =
        Node_context_loader.init
          cctxt
          ~data_dir
          ~irmin_cache_size
          ?log_kernel_debug_file
          ~store_access:Read_write
          ~context_access:Read_only
          l1_ctxt
          genesis_info
          ~lcc
          ~lpc
          ?last_whitelist_update
          kind
          current_protocol
          config
      in
      let internal_events =
        Tezos_base_unix.Internal_event_unix.make_with_defaults
          ~enable_default_daily_logs_at:
            Filename.Infix.(data_dir // "daily_logs")
          ()
      in
      let parameters =
        {
          External_interpreter.Parameters.base_dir = cctxt#get_base_dir;
          endpoint = cctxt#base;
          data_dir;
          irmin_cache_size;
          log_kernel_debug_file;
          genesis_info;
          lcc;
          lpc;
          kind;
          current_protocol;
          config;
          internal_events;
        }
      in
      start_external node_ctxt parameters
