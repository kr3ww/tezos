(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Functori <contact@functori.com>                        *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

module Parameters = struct
  type parameters = {
    base_dir : string;
    endpoint : Uri.t;
    data_dir : string;
    irmin_cache_size : int;
    log_kernel_debug_file : string option;
    genesis_info : Node_context.genesis_info;
    lcc : Node_context.lcc;
    lpc : Commitment.t option;
    kind : Kind.t;
    current_protocol : Node_context.current_protocol;
    config : Configuration.t;
    internal_events : Tezos_base.Internal_event_config.t;
  }

  let name = "interpreter"

  type _ request =
    | Interpret_block_messages : {
        protocol : Protocol_hash.t;
        predecessor : Layer1.head;
        block : Layer1.head;
        inbox : Inbox.t;
        messages : string list;
      }
        -> (Smart_rollup_context_hash.t * int * int64 * Z.t) request
    | Context_gc : Smart_rollup_context_hash.t -> unit request
    | Split_context : unit request
    | Cancel_context_gc : bool request
    | Is_finished_context_gc : bool request
    | Produce_serialized_output_proof : {
        protocol : Protocol_hash.t;
        context_hash : Smart_rollup_context_hash.t;
        outbox_level : int32;
        message_index : int;
      }
        -> string request
    | Reconfigure_event_logging :
        Tezos_base_unix.Internal_event_unix.Configuration.t
        -> unit request
    | Shutdown : Empty.t request
    | Refutation_init_and_play : {
        self : Signature.public_key_hash;
        conflict : Game.conflict;
        game : Game.t option;
        level : int32;
      }
        -> L1_operation.t option request
    | Refutation_play : {
        opponent : Signature.public_key_hash;
        game : Game.t;
        level : int32;
      }
        -> L1_operation.t option request
    | Refutation_shutdown : Signature.public_key_hash -> unit request
    | Refutation_current_games : Signature.public_key_hash list request

  type packed_request = Erequest : _ request -> packed_request

  let request_pp : type a. Format.formatter -> a request -> unit =
   fun ppf -> function
    | Interpret_block_messages {block : Layer1.head; _} ->
        Format.fprintf
          ppf
          "interpret inbox for block %a level %ld"
          Block_hash.pp
          block.hash
          block.level
    | Context_gc h ->
        Format.fprintf ppf "context GC at %a" Smart_rollup_context_hash.pp h
    | Cancel_context_gc -> Format.fprintf ppf "cancel GC"
    | Is_finished_context_gc -> Format.fprintf ppf "is finished GC"
    | Split_context -> Format.fprintf ppf "split context"
    | Produce_serialized_output_proof {outbox_level; message_index; _} ->
        Format.fprintf
          ppf
          "produce output proof for level %ld, message %d"
          outbox_level
          message_index
    | Reconfigure_event_logging _ ->
        Format.fprintf ppf "reconfigure event logging"
    | Shutdown -> Format.fprintf ppf "shutdown"
    | Refutation_init_and_play {conflict; level; _} ->
        Format.fprintf
          ppf
          "init refutation game for level %ld against %a"
          level
          Signature.Public_key_hash.pp
          conflict.other
    | Refutation_play {opponent; level; _} ->
        Format.fprintf
          ppf
          "play the refutation game for level %ld against %a"
          level
          Signature.Public_key_hash.pp
          opponent
    | Refutation_shutdown opponent ->
        Format.fprintf
          ppf
          "shutdown refutation game against %a"
          Signature.Public_key_hash.pp
          opponent
    | Refutation_current_games ->
        Format.pp_print_string ppf "refutation current games"

  let current_protocol_encoding : Node_context.current_protocol Data_encoding.t
      =
    let open Data_encoding in
    conv
      (fun Node_context.{hash; proto_level; constants} ->
        (hash, proto_level, constants))
      (fun (hash, proto_level, constants) -> {hash; proto_level; constants})
    @@ obj3
         (req "hash" Protocol_hash.encoding)
         (req "proto_level" int31)
         (req "constants" Rollup_constants.encoding)

  let lcc_encoding : Node_context.lcc Data_encoding.t =
    let open Data_encoding in
    conv
      (fun Node_context.{commitment; level} -> (commitment, level))
      (fun (commitment, level) -> {commitment; level})
    @@ obj2 (req "commitment" Commitment.Hash.encoding) (req "level" int32)

  let config_encoding =
    let open Data_encoding in
    conv
      (fun c ->
        Data_encoding.Json.to_string
          ~minify:true
          (Data_encoding.Json.construct Configuration.encoding c))
      (fun s ->
        Ezjsonm.value_from_string s
        |> Data_encoding.Json.destruct Configuration.encoding)
      string

  let parameters_encoding : parameters Data_encoding.t =
    let open Data_encoding in
    conv
      (fun {
             base_dir;
             endpoint;
             data_dir;
             irmin_cache_size;
             log_kernel_debug_file;
             genesis_info = {level; commitment_hash};
             lcc;
             lpc;
             kind;
             current_protocol;
             config;
             internal_events;
           } ->
        ( ( base_dir,
            endpoint,
            data_dir,
            irmin_cache_size,
            log_kernel_debug_file,
            (level, commitment_hash),
            lcc,
            lpc,
            kind,
            current_protocol ),
          (config, internal_events) ))
      (fun ( ( base_dir,
               endpoint,
               data_dir,
               irmin_cache_size,
               log_kernel_debug_file,
               (level, commitment_hash),
               lcc,
               lpc,
               kind,
               current_protocol ),
             (config, internal_events) ) ->
        {
          base_dir;
          endpoint;
          data_dir;
          irmin_cache_size;
          log_kernel_debug_file;
          genesis_info = {level; commitment_hash};
          lcc;
          lpc;
          kind;
          current_protocol;
          config;
          internal_events;
        })
    @@ merge_objs
         (obj10
            (req "base_dir" string)
            (req "endpoint" Tezos_rpc.Encoding.uri_encoding)
            (req "data_dir" string)
            (req "irmin_cache_size" int31)
            (opt "log_kernel_debug_file" string)
            (req
               "genesis_info"
               (obj2
                  (req "level" int32)
                  (req "commitment_hash" Commitment.Hash.encoding)))
            (req "lcc" lcc_encoding)
            (opt "lpc" Commitment.encoding)
            (req "kind" Kind.encoding)
            (req "current_protocol" current_protocol_encoding))
         (obj2
            (req "config" config_encoding)
            (req "internal_events" Tezos_base.Internal_event_config.encoding))

  let request_encoding =
    let open Data_encoding in
    union
      [
        case
          ~title:"interpret_block"
          (Tag 0)
          (obj6
             (req "request" (constant "interpret_block"))
             (req "protocol" Protocol_hash.encoding)
             (req "predecessor" Layer1.head_encoding)
             (req "block" Layer1.head_encoding)
             (req "inbox" Inbox.encoding)
             (req "messages" (list (string' Hex))))
          (function
            | Erequest
                (Interpret_block_messages
                  {protocol; predecessor; block; inbox; messages}) ->
                Some ((), protocol, predecessor, block, inbox, messages)
            | _ -> None)
          (fun ((), protocol, predecessor, block, inbox, messages) ->
            Erequest
              (Interpret_block_messages
                 {protocol; predecessor; block; inbox; messages}));
        case
          ~title:"context_gc"
          (Tag 1)
          (obj1 (req "context_gc" Smart_rollup_context_hash.encoding))
          (function Erequest (Context_gc h) -> Some h | _ -> None)
          (fun h -> Erequest (Context_gc h));
        case
          ~title:"cancel_context_gc"
          (Tag 101)
          (constant "cancel_context_gc")
          (function Erequest Cancel_context_gc -> Some () | _ -> None)
          (fun () -> Erequest Cancel_context_gc);
        case
          ~title:"is_finished_context_gc"
          (Tag 102)
          (constant "is_finished_context_gc")
          (function Erequest Is_finished_context_gc -> Some () | _ -> None)
          (fun () -> Erequest Is_finished_context_gc);
        case
          ~title:"split_context"
          (Tag 2)
          (constant "split_context")
          (function Erequest Split_context -> Some () | _ -> None)
          (fun () -> Erequest Split_context);
        case
          ~title:"produce_serialized_output_proof"
          (Tag 3)
          (obj5
             (req "request" (constant "produce_serialized_output_proof"))
             (req "protocol" Protocol_hash.encoding)
             (req "context_hash" Smart_rollup_context_hash.encoding)
             (req "outbox_level" int32)
             (req "message_index" int31))
          (function
            | Erequest
                (Produce_serialized_output_proof
                  {protocol; context_hash; outbox_level; message_index}) ->
                Some ((), protocol, context_hash, outbox_level, message_index)
            | _ -> None)
          (fun ((), protocol, context_hash, outbox_level, message_index) ->
            Erequest
              (Produce_serialized_output_proof
                 {protocol; context_hash; outbox_level; message_index}));
        case
          (Tag 4)
          ~title:"reconfigure_event_logging"
          Tezos_base_unix.Internal_event_unix.Configuration.encoding
          (function
            | Erequest (Reconfigure_event_logging c) -> Some c | _ -> None)
          (fun c -> Erequest (Reconfigure_event_logging c));
        case
          ~title:"shutdown"
          (Tag 5)
          (constant "shutdown")
          (function Erequest Shutdown -> Some () | _ -> None)
          (fun () -> Erequest Shutdown);
        case
          ~title:"refutation_init_and_play"
          (Tag 6)
          (obj5
             (req "request" (constant "refutation_init_and_play"))
             (req "self" Signature.Public_key_hash.encoding)
             (req "conflict" Game.conflict_encoding)
             (opt "game" Game.encoding)
             (req "level" int32))
          (function
            | Erequest (Refutation_init_and_play {self; conflict; game; level})
              ->
                Some ((), self, conflict, game, level)
            | _ -> None)
          (fun ((), self, conflict, game, level) ->
            Erequest (Refutation_init_and_play {self; conflict; game; level}));
        case
          ~title:"refutation_play"
          (Tag 7)
          (obj4
             (req "request" (constant "refutation_play"))
             (req "opponent" Signature.Public_key_hash.encoding)
             (req "game" Game.encoding)
             (req "level" int32))
          (function
            | Erequest (Refutation_play {opponent; game; level}) ->
                Some ((), opponent, game, level)
            | _ -> None)
          (fun ((), opponent, game, level) ->
            Erequest (Refutation_play {opponent; game; level}));
        case
          ~title:"refutation_shutdown"
          (Tag 8)
          (obj2
             (req "request" (constant "refutation_shutdown"))
             (req "opponent" Signature.Public_key_hash.encoding))
          (function
            | Erequest (Refutation_shutdown opponent) -> Some ((), opponent)
            | _ -> None)
          (fun ((), opponent) -> Erequest (Refutation_shutdown opponent));
        case
          ~title:"refutation_current_games"
          (Tag 9)
          (obj1 (req "request" (constant "refutation_current_games")))
          (function Erequest Refutation_current_games -> Some () | _ -> None)
          (fun () -> Erequest Refutation_current_games);
      ]

  let result_encoding : type a. a request -> a Data_encoding.t = function
    | Interpret_block_messages _ ->
        Data_encoding.(
          obj4
            (req "context_hash" Smart_rollup_context_hash.encoding)
            (req "nb_messages" int31)
            (req "num_ticks" int64)
            (req "tick" z))
    | Context_gc _ -> Data_encoding.unit
    | Cancel_context_gc -> Data_encoding.bool
    | Is_finished_context_gc -> Data_encoding.bool
    | Split_context -> Data_encoding.unit
    | Produce_serialized_output_proof _ -> Data_encoding.string' Hex
    | Reconfigure_event_logging _ -> Data_encoding.unit
    | Shutdown -> assert false
    | Refutation_init_and_play _ -> Data_encoding.option L1_operation.encoding
    | Refutation_play _ -> Data_encoding.option L1_operation.encoding
    | Refutation_shutdown _ -> Data_encoding.unit
    | Refutation_current_games ->
        Data_encoding.list Signature.Public_key_hash.encoding

  let magic = Bytes.of_string "SMART_ROLLUP_NODE_INTERPRETER_0"

  let socket_path_prefix = "smart-rollup-node-interpreter-"

  let socket_path ~socket_dir ~pid =
    let filename = Format.sprintf "%s%d" socket_path_prefix pid in
    Filename.concat socket_dir filename

  let internal_events {internal_events; _} = internal_events

  let reconfigure_event_logging_request config =
    Reconfigure_event_logging config

  let terminate_request = Erequest Shutdown

  let external_process_name = "interpreter"

  let command_line_args ~socket_dir =
    (external_process_name, ["--socket-dir"; socket_dir])

  let hypervisor_name = external_process_name ^ "-hypervisor"

  let share_sink = true

  type notification = Context_gc_terminated

  let notification_encoding =
    let open Data_encoding in
    conv
      (function Context_gc_terminated -> ())
      (fun () -> Context_gc_terminated)
      (constant "context_gc_terminated")
end

module Processing = struct
  type state = {
    notify : Parameters.notification -> unit Lwt.t;
    node_ctxt :
      < context : Store_sigs.rw ; store : Store_sigs.ro > Node_context.t;
  }

  let initial_state ~notify
      Parameters.
        {
          base_dir;
          endpoint;
          data_dir;
          irmin_cache_size;
          log_kernel_debug_file;
          genesis_info;
          lcc;
          lpc;
          kind;
          current_protocol;
          config;
          internal_events = _;
        } =
    let open Lwt_result_syntax in
    let rpc_config =
      Tezos_rpc_http_client_unix.RPC_client_unix.
        {
          default_config with
          media_type = Daemon_config.default_media_type;
          endpoint;
        }
    in
    let cctxt =
      new Client_context_unix.unix_full
        ~base_dir
        ~chain:Daemon_config.default_chain
        ~block:Daemon_config.default_block
        ~confirmations:None
        ~password_filename:None
        ~rpc_config
        ~verbose_rpc_error_diagnostics:false
    in
    Client_main_run.register_default_signer (cctxt :> Client_context.io_wallet) ;
    let*? l1_ctxt =
      Layer1.create
        ~name:"layer1_external_interpreter"
        ~reconnection_delay:config.reconnection_delay
        ~l1_blocks_cache_size:config.l1_blocks_cache_size
        cctxt
    in
    (* TODO: Refine node_ctxt with minimal information for interpreter.

       We don't need a full node context in principle to evaluate the PVM, so we
       could e.g. make node_ctxt an object to use subtyping where needed.  In
       particular [lpc] and [lcc] are not accurate, which is not important here
       as the external interpreter don't need them. *)
    let* node_ctxt =
      Node_context_loader.init
        cctxt
        ~data_dir
        ~irmin_cache_size
        ?log_kernel_debug_file
        ~store_access:Read_only
        ~context_access:Read_write
        l1_ctxt
        genesis_info
        ~lcc
        ~lpc
        kind
        current_protocol
        config
    in
    return {node_ctxt; notify}

  let handle_request :
      type a.
      Parameters.parameters ->
      state ->
      a Parameters.request ->
      [ `Continue of
        (a
        * (Tezos_profiler.Profiler.report option
          * Tezos_profiler.Profiler.report option)
          option)
        tzresult
        * state
      | `Stop ]
      Lwt.t =
   fun _parameters ({node_ctxt; notify} as state) ->
    let open Lwt_syntax in
    let continue res =
      let res =
        match res with Error errs -> Error errs | Ok res -> Ok (res, None)
      in
      return (`Continue (res, state))
    in
    function
    | Interpret_block_messages {protocol; predecessor; block; inbox; messages}
      ->
        let open Lwt_result_syntax in
        let*! res =
          let*? (module Plugin) =
            Protocol_plugins.proto_plugin_for_protocol protocol
          in
          let* predecessor_ctxt =
            Node_context.context_of_head node_ctxt predecessor
          in
          let* ctxt, num_messages, num_ticks, initial_tick =
            Interpreter.process_head
              (module Plugin)
              node_ctxt
              predecessor_ctxt
              ~predecessor
              block
              (inbox, messages)
          in
          let*! context_hash = Context.commit ctxt in
          return (context_hash, num_messages, num_ticks, initial_tick)
        in
        continue res
    | Context_gc h ->
        let* () = Context.gc node_ctxt.context h in
        let _ =
          let* () = Context.wait_gc_completion node_ctxt.context in
          notify Parameters.Context_gc_terminated
        in
        continue (Ok ())
    | Cancel_context_gc ->
        let cancelled = Context.cancel_gc node_ctxt.context in
        continue (Ok cancelled)
    | Is_finished_context_gc ->
        continue (Ok (Context.is_gc_finished node_ctxt.context))
    | Split_context ->
        Context.split node_ctxt.context ;
        continue (Ok ())
    | Produce_serialized_output_proof
        {protocol; context_hash; outbox_level; message_index} ->
        let open Lwt_result_syntax in
        let*! res =
          let*? (module Plugin) =
            Protocol_plugins.proto_plugin_for_protocol protocol
          in
          let*! ctxt = Context.checkout node_ctxt.context context_hash in
          let* ctxt =
            match ctxt with
            | None ->
                failwith
                  "Cannot checkout context at LCC to execute outbox messages"
            | Some ctxt -> return ctxt
          in
          let*! state = Context.PVMState.find ctxt in
          match state with
          | None -> failwith "No PVM state at LCC to execute outbox messages"
          | Some state ->
              Plugin.Pvm.produce_serialized_output_proof
                node_ctxt
                state
                ~outbox_level
                ~message_index
        in
        continue res
    | Refutation_init_and_play {self; conflict; game; level} ->
        let open Lwt_result_syntax in
        let*! res =
          Refutation_player.init_and_play
            Return_operation
            node_ctxt
            ~self
            ~conflict
            ~game
            ~level
        in
        continue res
    | Refutation_play {opponent; game; level} ->
        let open Lwt_result_syntax in
        let*! res =
          Refutation_player.play Return_operation opponent game ~level
        in
        continue (Ok res)
    | Refutation_shutdown opponent ->
        let open Lwt_result_syntax in
        let*! res = Refutation_player.shutdown opponent in
        continue (Ok res)
    | Refutation_current_games ->
        let res = Refutation_player.current_games () in
        continue (Ok res)
    | Shutdown ->
        let* () = Lwt_io.flush_all () in
        let* _ = Node_context_loader.close node_ctxt in
        return `Stop
    | Reconfigure_event_logging config ->
        let* res =
          Tezos_base_unix.Internal_event_unix.Configuration.reapply config
        in
        continue res
end

module Interpreter =
  Tezos_base_unix.External_process_main.Make (Parameters) (Processing)
module Hypervisor = Tezos_base_unix.Hypervisor_process_main.Make (Parameters)

module Command_line = struct
  let parse_args name =
    let socket_dir = ref None in
    let args =
      Arg.
        [
          ( "--socket-dir",
            String
              (fun s ->
                if not (Sys.file_exists s && Sys.is_directory s) then
                  raise
                    (Arg.Bad
                       (Format.sprintf "File '%s' is not a valid directory" s))
                else socket_dir := Some s),
            Format.sprintf
              {|<dir>
      When provided, the %s will communicate through a socket located
      in 'dir>. By default, the %s will
      communicate through its standard input and output.|}
              name
              name );
          ( "--version",
            Unit
              (fun () ->
                Format.printf
                  "%s\n"
                  Tezos_version_value.Bin_version.octez_version_string ;
                Stdlib.exit 0),
            " Display version information" );
        ]
    in
    let usage_msg =
      Format.sprintf "%s [--version] [--socket-dir <dir>]" Sys.argv.(0)
    in
    Arg.parse
      args
      (fun s -> raise (Arg.Bad (Format.sprintf "Unexpected argument: %s" s)))
      usage_msg ;
    match !socket_dir with
    | Some s -> s
    | None ->
        raise (Arg.Bad (Format.sprintf "%s: please provide --socket-dir" name))

  let run name main =
    let socket_dir = parse_args name in
    let main_promise = main ~socket_dir in
    Stdlib.exit
      (let open Lwt_syntax in
       Lwt.Exception_filter.(set handle_all_except_runtime) ;
       Lwt_main.run
         (let* r = Lwt_exit.wrap_and_exit main_promise in
          match r with
          | Ok () -> Lwt_exit.exit_and_wait 0
          | Error err ->
              Format.eprintf "%a\n%!" pp_print_trace err ;
              Lwt_exit.exit_and_wait 1))

  module Interpreter = struct
    let run () = run Parameters.external_process_name Interpreter.main
  end

  module Hypervisor = struct
    let run () = run Parameters.hypervisor_name Hypervisor.main
  end
end
