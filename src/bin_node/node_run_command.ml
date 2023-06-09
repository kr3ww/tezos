(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2018 Dynamic Ledger Solutions, Inc. <contact@tezos.com>     *)
(* Copyright (c) 2019-2021 Nomadic Labs, <contact@nomadic-labs.com>          *)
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

type error += Non_private_sandbox of P2p_addr.t

type error += Invalid_sandbox_file of string

let () =
  register_error_kind
    `Permanent
    ~id:"main.run.non_private_sandbox"
    ~title:"Forbidden public sandbox"
    ~description:"A sandboxed node should not listen on a public address."
    ~pp:(fun ppf addr ->
      Format.fprintf
        ppf
        "The node is configured to listen on a public address (%a), while only \
         'private' networks are authorised with `--sandbox`.\n\
        \           See `%s run --help` on how to change the listening address."
        Ipaddr.V6.pp
        addr
        Sys.argv.(0))
    Data_encoding.(obj1 (req "addr" P2p_addr.encoding))
    (function Non_private_sandbox addr -> Some addr | _ -> None)
    (fun addr -> Non_private_sandbox addr) ;
  register_error_kind
    `Permanent
    ~id:"main.run.invalid_sandbox_file"
    ~title:"Invalid sandbox file"
    ~description:"The provided sandbox file is not a valid sandbox JSON file."
    ~pp:(fun ppf s ->
      Format.fprintf ppf "The file '%s' is not a valid JSON sandbox file" s)
    Data_encoding.(obj1 (req "sandbox_file" string))
    (function Invalid_sandbox_file s -> Some s | _ -> None)
    (fun s -> Invalid_sandbox_file s)

module Event = struct
  include Internal_event.Simple

  let section = ["node"; "main"]

  let disabled_discovery_addr =
    declare_0
      ~section
      ~name:"disabled_discovery_addr"
      ~msg:"disabled local peer discovery"
      ~level:Notice
      ()

  let disabled_listen_addr =
    declare_0
      ~section
      ~name:"disabled_listen_addr"
      ~msg:"disabled P2P server"
      ~level:Notice
      ()

  let disabled_config_validation =
    declare_0
      ~section
      ~name:"disabled_config_validation"
      ~msg:"disabled node configuration validation"
      ~level:Warning
      ()

  let starting_local_rpc_server =
    declare_1
      ~section
      ~name:"starting_local_rpc_server"
      ~msg:"starting node's local RPC server on socket {socket_path})"
      ~level:Info
      ("socket_path", Data_encoding.string)

  let rpc_process_started =
    declare_1
      ~section
      ~name:"rpc_process_started"
      ~msg:"RPC process was started on pid {pid}"
      ~level:Notice
      ("pid", Data_encoding.int31)

  let starting_metrics_server =
    declare_2
      ~section
      ~name:"starting_metrics_server"
      ~msg:"starting metrics server on {host}:{port}"
      ~level:Notice
      ("host", Data_encoding.string)
      ("port", Data_encoding.uint16)

  let starting_node =
    declare_3
      ~section
      ~name:"starting_node"
      ~msg:"starting the Tezos node v{version} ({git_info})"
      ~level:Notice
      ("chain", Distributed_db_version.Name.encoding)
      ~pp2:Tezos_version.Version.pp
      ("version", Tezos_version.Node_version.version_encoding)
      ("git_info", Data_encoding.string)

  let node_is_ready =
    declare_0
      ~section
      ~name:"node_is_ready"
      ~msg:"the Tezos node is now running"
      ~level:Notice
      ()

  let shutting_down_node =
    declare_0
      ~section
      ~name:"shutting_down_node"
      ~msg:"shutting down the Tezos node"
      ~level:Notice
      ()

  let shutting_down_rpc_server =
    declare_0
      ~section
      ~name:"shutting_down_rpc_server"
      ~msg:"shutting down the RPC server"
      ~level:Info
      ()

  let shutting_down_local_rpc_server =
    declare_0
      ~section
      ~name:"shutting_down_local_rpc_server"
      ~msg:"shutting down the local RPC server"
      ~level:Info
      ()

  let bye =
    (* Note that "exit_code" may be negative in case of signals. *)
    declare_1
      ~section
      ~name:"bye"
      ~msg:"bye"
      ~level:Notice
      (* may be negative in case of signals *)
      ("exit_code", Data_encoding.int31)

  let metrics_ended =
    declare_1
      ~section
      ~name:"metrics_ended"
      ~level:Error
      ~msg:"metrics server ended with error {stacktrace}"
      ("stacktrace", Data_encoding.string)

  let incorrect_history_mode =
    declare_2
      ~section
      ~name:"incorrect_history_mode"
      ~msg:
        "The given history mode {given_history_mode} does not correspond to \
         the stored history mode {stored_history_mode}. If you wish to force \
         the switch, use the flag '--force-history-mode-switch'."
      ~level:Error
      ~pp1:History_mode.pp
      ("given_history_mode", History_mode.encoding)
      ~pp2:History_mode.pp
      ("stored_history_mode", History_mode.encoding)

  let rpc_process_exited_abnormally =
    let open Unix in
    let exit_status_encoding =
      let open Data_encoding in
      union
        [
          case
            (Tag 0)
            ~title:"wexited"
            int31
            (function WEXITED i -> Some i | _ -> None)
            (fun i -> WEXITED i);
          case
            (Tag 1)
            ~title:"wsignaled"
            int31
            (function WSIGNALED i -> Some i | _ -> None)
            (fun i -> WSIGNALED i);
          case
            (Tag 2)
            ~title:"wstopped"
            int31
            (function WSTOPPED i -> Some i | _ -> None)
            (fun i -> WSTOPPED i);
        ]
    in
    declare_2
      ~section
      ~level:Error
      ~name:"rpc_process_exited_status"
      ~msg:"rpc process (pid {pid}) {status_msg}"
      ("pid", Data_encoding.int31)
      ~pp2:(fun fmt status ->
        match status with
        | WEXITED i ->
            Format.fprintf fmt "terminated abnormally with exit code %i" i
        | WSIGNALED i ->
            Format.fprintf
              fmt
              "was killed by signal %s"
              (Lwt_exit.signal_name i)
        | WSTOPPED i ->
            Format.fprintf
              fmt
              "was stopped by signal %s"
              (Lwt_exit.signal_name i))
      ("status_msg", exit_status_encoding)

  let cannot_start_rpc_process =
    declare_1
      ~section
      ~name:"cannot_start_rpc_process"
      ~level:Error
      ~msg:"cannot start rpc process: {trace}"
      ("trace", Data_encoding.string)

  let waiting_for_rpc_process_restart =
    declare_1
      ~section
      ~name:"waiting_for_rpc_process_restart"
      ~level:Error
      ~msg:"restarting RPC process in {sleep} seconds"
      ("sleep", Data_encoding.float)
end

open Filename.Infix

let init_identity_file (config : Config_file.t) =
  let check_data_dir ~data_dir =
    let dummy_genesis =
      {
        Genesis.time = Time.Protocol.epoch;
        block = Block_hash.zero;
        protocol = Protocol_hash.zero;
      }
    in
    Data_version.ensure_data_dir ~mode:Exists dummy_genesis data_dir
  in
  let identity_file =
    config.data_dir // Data_version.default_identity_file_name
  in
  Identity_file.init
    ~check_data_dir
    ~identity_file
    ~expected_pow:config.p2p.expected_pow

let init_node ?sandbox ?target ~identity ~singleprocess ~internal_events
    ~force_history_mode_switch (config : Config_file.t) =
  let open Lwt_result_syntax in
  (* TODO "WARN" when pow is below our expectation. *)
  let*! () =
    if config.disable_config_validation then
      Event.(emit disabled_config_validation) ()
    else Lwt.return_unit
  in
  let* discovery_addr, discovery_port =
    match config.p2p.discovery_addr with
    | None ->
        let*! () = Event.(emit disabled_discovery_addr) () in
        return (None, None)
    | Some addr -> (
        let* addrs = Config_file.resolve_discovery_addrs addr in
        match addrs with
        | [] -> failwith "Cannot resolve P2P discovery address: %S" addr
        | (addr, port) :: _ -> return (Some addr, Some port))
  in
  let* listening_addr, listening_port =
    match config.p2p.listen_addr with
    | None ->
        let*! () = Event.(emit disabled_listen_addr) () in
        return (None, None)
    | Some addr -> (
        let* addrs = Config_file.resolve_listening_addrs addr in
        match addrs with
        | [] -> failwith "Cannot resolve P2P listening address: %S" addr
        | (addr, port) :: _ -> return (Some addr, Some port))
  in
  let* p2p_config =
    match (listening_addr, sandbox) with
    | Some addr, Some _ when Ipaddr.V6.(compare addr unspecified) = 0 ->
        return_none
    | Some addr, Some _ when not (Ipaddr.V6.is_private addr) ->
        tzfail (Non_private_sandbox addr)
    | None, Some _ -> return_none
    | _ ->
        let* trusted_points =
          Config_file.resolve_bootstrap_addrs
            (Config_file.bootstrap_peers config)
        in
        let advertised_port : P2p_addr.port option =
          Option.either config.p2p.advertised_net_port listening_port
        in
        let p2p_config : P2p.config =
          {
            listening_addr;
            listening_port;
            advertised_port;
            discovery_addr;
            discovery_port;
            trusted_points;
            peers_file = config.data_dir // Data_version.default_peers_file_name;
            private_mode = config.p2p.private_mode;
            reconnection_config = config.p2p.reconnection_config;
            identity;
            proof_of_work_target =
              Tezos_crypto.Crypto_box.make_pow_target config.p2p.expected_pow;
            trust_discovered_peers = sandbox <> None;
            disable_peer_discovery = config.p2p.disable_peer_discovery;
          }
        in
        return_some (p2p_config, config.p2p.limits)
  in
  let* sandbox_param =
    match (config.blockchain_network.genesis_parameters, sandbox) with
    | None, None -> return_none
    | Some parameters, None ->
        return_some (parameters.context_key, parameters.values)
    | _, Some filename ->
        let* json =
          trace (Invalid_sandbox_file filename)
          @@ Lwt_utils_unix.Json.read_file filename
        in
        return_some ("sandbox_parameter", json)
  in
  let genesis = config.blockchain_network.genesis in
  let patch_context =
    Some (Patch_context.patch_context genesis sandbox_param)
  in
  let node_config : Node.config =
    {
      genesis;
      chain_name = config.blockchain_network.chain_name;
      sandboxed_chain_name = config.blockchain_network.sandboxed_chain_name;
      user_activated_upgrades =
        config.blockchain_network.user_activated_upgrades;
      user_activated_protocol_overrides =
        config.blockchain_network.user_activated_protocol_overrides;
      operation_metadata_size_limit =
        config.shell.block_validator_limits.operation_metadata_size_limit;
      patch_context;
      data_dir = config.data_dir;
      internal_events;
      store_root = Data_version.store_dir config.data_dir;
      context_root = Data_version.context_dir config.data_dir;
      protocol_root = Data_version.protocol_dir config.data_dir;
      p2p = p2p_config;
      target;
      enable_testchain = config.p2p.enable_testchain;
      disable_mempool = config.p2p.disable_mempool;
      dal = config.dal;
    }
  in
  let* () =
    match config.shell.history_mode with
    | Some history_mode when force_history_mode_switch ->
        Store.may_switch_history_mode
          ~store_dir:node_config.store_root
          ~context_dir:node_config.context_root
          genesis
          ~new_history_mode:history_mode
    | _ -> return_unit
  in
  let version =
    Tezos_version.Version.to_string Tezos_version_value.Current_git_info.version
  in
  let commit_info =
    ({
       commit_hash = Tezos_version_value.Current_git_info.commit_hash;
       commit_date = Tezos_version_value.Current_git_info.committer_date;
     }
      : Tezos_version.Node_version.commit_info)
  in
  Node.create
    ~sandboxed:(sandbox <> None)
    ?sandbox_parameters:(Option.map snd sandbox_param)
    ~singleprocess
    ~version
    ~commit_info
    node_config
    config.shell.peer_validator_limits
    config.shell.block_validator_limits
    config.shell.prevalidator_limits
    config.shell.chain_validator_limits
    config.shell.history_mode

(* Add default accepted CORS headers *)
let sanitize_cors_headers ~default headers =
  List.map String.lowercase_ascii headers
  |> String.Set.of_list
  |> String.Set.(union (of_list default))
  |> String.Set.elements

let rpc_metrics =
  Prometheus.Summary.v_labels
    ~label_names:["endpoint"; "method"]
    ~help:"RPC endpoint call counts and sum of execution times."
    ~namespace:Tezos_version.Node_version.namespace
    ~subsystem:"rpc"
    "calls"

module Metrics_server = Prometheus_app.Cohttp (Cohttp_lwt_unix.Server)

let rpc_socket_path ~socket_dir ~id ~pid =
  let filename =
    Format.sprintf "%s%d-%d.sock" "octez-node-rpc-socket-" pid id
  in
  Filename.concat socket_dir filename

let launch_rpc_process ~id (config : Config_file.t) node (addr, port) =
  let open Lwt_result_syntax in
  let version = Tezos_version_value.Current_git_info.version in
  let commit_info =
    ({
       commit_hash = Tezos_version_value.Current_git_info.commit_hash;
       commit_date = Tezos_version_value.Current_git_info.committer_date;
     }
      : Tezos_version.Node_version.commit_info)
  in
  let dir = Node.build_rpc_directory ~version ~commit_info node in
  let dir = Node_directory.build_node_directory config dir in
  let dir =
    Tezos_rpc.Directory.register_describe_directory_service
      dir
      Tezos_rpc.Service.description_service
  in
  let media_types = config.rpc.media_type in
  let*! acl_policy = RPC_server.Acl.resolve_domain_names config.rpc.acl in
  let acl =
    let open RPC_server.Acl in
    find_policy acl_policy (Ipaddr.V6.to_string addr, Some port)
    |> Option.value_f ~default:(fun () -> default addr)
  in
  let cors_headers =
    sanitize_cors_headers ~default:["Content-Type"] config.rpc.cors_headers
  in
  let cors =
    RPC_server.
      {
        allowed_origins = config.rpc.cors_origins;
        allowed_headers = cors_headers;
      }
  in
  let socket_dir = Tezos_base_unix.Socket.get_temporary_socket_dir () in
  let pid = Unix.getpid () in
  let socket_path = rpc_socket_path ~id ~socket_dir ~pid in
  let mode = `Unix_domain_socket (`File socket_path) in
  let*! () = Event.(emit starting_local_rpc_server) socket_path in
  let server =
    RPC_server.init_server
      ~cors
      ~acl
      ~media_types:(Media_type.Command_line.of_command_line media_types)
      dir
  in
  let callback (conn : Cohttp_lwt_unix.Server.conn) req body =
    let path = Cohttp_lwt.Request.uri req |> Uri.path in
    if path = "/metrics" then
      let*! response = Metrics_server.callback conn req body in
      Lwt.return (`Response response)
    else Tezos_rpc_http_server.RPC_server.resto_callback server conn req body
  in
  let update_metrics uri meth =
    Prometheus.Summary.(time (labels rpc_metrics [uri; meth]) Sys.time)
  in
  let callback =
    RPC_middleware.rpc_metrics_transform_callback ~update_metrics dir callback
  in
  Lwt.catch
    (fun () ->
      let*! () = RPC_server.launch server ~callback mode in
      return (server, socket_path))
    (function
      (* TODO: Improve error management if the socket is not accessible ?
      *)
      | exn -> fail_with_exn exn)

let init_local_rpc id (config : Config_file.t) node addr =
  let open Lwt_result_syntax in
  let* rpc_server, socket_path = launch_rpc_process ~id config node addr in
  return (rpc_server, socket_path)

module RPC_server_worker : sig
  type t

  val create :
    forward_to:string -> Config_file.t -> Internal_event_config.t -> t

  val start : t -> (unit, Error_monad.tztrace) result Lwt.t

  val stop : t -> unit
end = struct
  type server = {
    process : Lwt_process.process_none;
    socket_fd : Lwt_unix.file_descr;
    socket_path : string;
  }

  type t = {
    rpc_config : Config_file.rpc;
    events_config : Internal_event_config.t;
    mutable server : server option;
    stop : (int * Unix.process_status) Lwt.t;
    stopper : (int * Unix.process_status) Lwt.u;
    rpc_forward_socket_path : string;
  }

  let create ~forward_to (config : Config_file.t) events_config =
    let stop, stopper = Lwt.wait () in
    {
      rpc_config = config.rpc;
      events_config;
      server = None;
      stop;
      stopper;
      rpc_forward_socket_path = forward_to;
    }

  let stop t = Lwt.wakeup t.stopper (0, Lwt_unix.WSTOPPED 0)

  let shutdown t =
    let open Lwt_syntax in
    let* () = Event.(emit shutting_down_rpc_server) () in
    match t.server with
    | None -> return_unit
    | Some p ->
        p.process#kill 9 ;
        let* () = Lwt_unix.close p.socket_fd in
        Lwt_unix.unlink p.socket_path

  let run_server t () =
    let open Lwt_result_syntax in
    let socket_dir = Tezos_base_unix.Socket.get_temporary_socket_dir () in
    let socket_dir_arg = ["--socket-dir"; socket_dir] in
    let args = ["octez-rpc-process"] @ socket_dir_arg in
    let process =
      Lwt_process.open_process_none
        ~stdout:(`FD_copy Unix.stdout)
        ~stderr:(`FD_copy Unix.stderr)
        (Sys.executable_name, Array.of_list args)
    in
    let pid = process#pid in
    let socket_path = Octez_rpc_process.Main.socket_path socket_dir pid in
    let* socket_fd =
      let* fds = Tezos_base_unix.Socket.bind (Unix socket_path) in
      match fds with
      | [socket_fd] -> return socket_fd
      | _ ->
          (* This assertions holds as long as
             Tezos_base_unix.Socket.bind returns a single list element
             when binding Unix sockets. *)
          assert false
    in
    let*! socket_fd, _ = Lwt_unix.accept socket_fd in
    let* () =
      Tezos_base_unix.Socket.handshake
        socket_fd
        Octez_rpc_process.Main.socket_magic
    in
    let parameters =
      Octez_rpc_process.Main.
        {
          rpc = t.rpc_config;
          internal_events = t.events_config;
          rpc_forward_socket_path = t.rpc_forward_socket_path;
        }
    in
    let* () =
      Socket.send
        socket_fd
        Octez_rpc_process.Main.parameters_encoding
        parameters
    in
    let* () = Socket.recv socket_fd Data_encoding.unit in
    let*! () = Event.(emit rpc_process_started) pid in
    t.server <- Some {process; socket_fd; socket_path} ;
    return t

  (* Evaluates [f]. If [f] fails, the error is caught, printed, and
     [f] is re-evaluated after a [backoff] delay. The delay increases
     at each failing try. *)
  let rec may_start backoff f =
    let open Lwt_result_syntax in
    let timestamp, sleep = backoff in
    let now = Time.System.now () in
    let diff = Ptime.diff now timestamp in
    if Ptime.Span.to_float_s diff > sleep then
      protect
        (fun () -> f ())
        ~on_error:(function
          | errs ->
              let*! () =
                Event.(
                  emit
                    cannot_start_rpc_process
                    (Format.asprintf "%a" pp_print_trace errs))
              in
              may_start (Time.System.now (), sleep *. 1.2) f)
    else
      let*! () = Event.(emit waiting_for_rpc_process_restart sleep) in
      let*! () = Lwt_unix.sleep sleep in
      may_start (timestamp, sleep) f

  (* Watch_dog make sure that the RPC server is restarted as soon as
     the process associated to it terminates. *)
  let watch_dog run_server =
    let open Lwt_result_syntax in
    let rec loop t =
      match t.server with
      | None ->
          let* new_server = may_start (Time.System.epoch, 0.5) run_server in
          loop new_server
      | Some p ->
          let*! _, status =
            Lwt.choose [Lwt_unix.waitpid [] p.process#pid; t.stop]
          in
          if Lwt.is_sleeping Lwt_exit.clean_up_starts then (
            t.server <- None ;
            let*! () =
              Event.(emit rpc_process_exited_abnormally) (p.process#pid, status)
            in
            let* new_server = may_start (Time.System.epoch, 0.5) run_server in
            loop new_server)
          else
            let*! () = shutdown t in
            return_unit
    in
    loop

  let start server =
    let open Lwt_result_syntax in
    let* new_server = run_server server () in
    let () =
      Lwt.async (fun () ->
          let*! res = watch_dog (run_server server) new_server in
          match res with
          | Ok () -> Lwt.return_unit
          | Error err ->
              Format.printf "%a" Error_monad.pp_print_trace err ;
              Lwt.return_unit)
    in
    return_unit
end

let metrics_serve metrics_addrs =
  let open Lwt_result_syntax in
  let* addrs = List.map_ep Config_file.resolve_metrics_addrs metrics_addrs in
  let*! servers =
    List.map_p
      (fun (addr, port) ->
        let host = Ipaddr.V6.to_string addr in
        let*! () = Event.(emit starting_metrics_server) (host, port) in
        let*! ctx = Conduit_lwt_unix.init ~src:host () in
        let ctx = Cohttp_lwt_unix.Net.init ~ctx () in
        let mode = `TCP (`Port port) in
        let callback = Metrics_server.callback in
        Cohttp_lwt_unix.Server.create
          ~ctx
          ~mode
          (Cohttp_lwt_unix.Server.make ~callback ()))
      (List.flatten addrs)
  in
  return servers

(* This call is not strictly necessary as the parameters are initialized
   lazily the first time a Sapling operation (validation or forging) is
   done. This is what the client does.
   For a long running binary however it is important to make sure that the
   parameters files are there at the start and avoid failing much later while
   validating an operation. Plus paying this cost upfront means that the first
   validation will not be more expensive. *)
let init_zcash () =
  try
    Tezos_sapling.Core.Validator.init_params () ;
    Lwt.return_unit
  with exn ->
    Lwt.fail_with
      (Printf.sprintf
         "Failed to initialize Zcash parameters: %s"
         (Printexc.to_string exn))

let init_rpc (config : Config_file.t) node internal_events =
  let open Lwt_result_syntax in
  (* Start RPC process only when at least one listen addr is given. *)
  if config.rpc.listen_addrs = [] then return []
  else
    (* Starts the node's local RPC server that aims to handle the RPCs
       forwarded by the rpc_process, if they cannot be processed by
       the rpc_process itself. *)
    (* Start one rpc_process for each rpc endpoint. *)
    let id = ref 0 in
    let* rpc_servers =
      List.concat_map_es
        (fun addr ->
          let* addrs = Config_file.resolve_rpc_listening_addrs addr in
          match addrs with
          | [] -> failwith "Cannot resolve listening address: %S" addr
          | addrs ->
              List.map_es
                (fun (p2p_point : P2p_point.Id.t) ->
                  let id =
                    let curid = !id in
                    incr id ;
                    curid
                  in
                  let* local_rpc_server, rpc_socket_path =
                    init_local_rpc id config node p2p_point
                  in
                  let addr = Format.asprintf "%a" P2p_point.Id.pp p2p_point in
                  (* Update the config sent to the rpc_process to
                     start so that it contains a single listen
                     address. *)
                  let config =
                    {config with rpc = {config.rpc with listen_addrs = [addr]}}
                  in
                  let rpc_process =
                    RPC_server_worker.create
                      ~forward_to:rpc_socket_path
                      config
                      internal_events
                  in
                  let* () = RPC_server_worker.start rpc_process in
                  return (local_rpc_server, rpc_process))
                addrs)
        config.rpc.listen_addrs
    in
    return rpc_servers

let run ?verbosity ?sandbox ?target ?(cli_warnings = [])
    ?ignore_testchain_warning ~singleprocess ~force_history_mode_switch
    (config : Config_file.t) =
  let open Lwt_result_syntax in
  (* Main loop *)
  let internal_events =
    match config.internal_events with
    | Some ie -> ie
    | None ->
        Tezos_base_unix.Internal_event_unix.make_with_defaults
          ~enable_default_daily_logs_at:
            Filename.Infix.(config.data_dir // "daily_logs")
          ?verbosity
          ~log_cfg:config.log
          ()
  in
  let*! () =
    Tezos_base_unix.Internal_event_unix.init ~config:internal_events ()
  in
  let*! () =
    Lwt_list.iter_s (fun evt -> Internal_event.Simple.emit evt ()) cli_warnings
  in
  let* () =
    Data_version.ensure_data_dir
      ~mode:Is_compatible
      config.blockchain_network.genesis
      config.data_dir
  in
  let* () = Config_validation.check ?ignore_testchain_warning config in
  let* identity = init_identity_file config in
  Updater.init (Data_version.protocol_dir config.data_dir) ;
  let*! () =
    Event.(emit starting_node)
      ( config.blockchain_network.chain_name,
        Tezos_version_value.Current_git_info.version,
        Tezos_version_value.Current_git_info.abbreviated_commit_hash )
  in
  let*! () = init_zcash () in
  let* () =
    let find_srs_files () = Tezos_base.Dal_srs.find_trusted_setup_files () in
    Tezos_crypto_dal.Cryptobox.Config.init_dal ~find_srs_files config.dal
  in
  let*! node =
    init_node
      ?sandbox
      ?target
      ~internal_events
      ~identity
      ~singleprocess
      ~force_history_mode_switch
      config
  in
  let*! () =
    Result.iter_error_s
      (function
        | Store_errors.Cannot_switch_history_mode {previous_mode; next_mode}
          :: _ ->
            Event.(emit incorrect_history_mode) (previous_mode, next_mode)
        | _ -> Lwt.return_unit)
      node
  in
  let*? node in
  let node_downer =
    Lwt_exit.register_clean_up_callback ~loc:__LOC__ (fun _ ->
        let*! () = Event.(emit shutting_down_node) () in
        Node.shutdown node)
  in
  let* rpc_servers = init_rpc config node internal_events in
  let rpc_downer =
    Lwt_exit.register_clean_up_callback
      ~loc:__LOC__
      ~after:[node_downer]
      (fun _ ->
        let*! () = Event.(emit shutting_down_local_rpc_server) () in
        let*! () =
          List.iter_p
            (fun (local_server, rpc_process) ->
              let*! () = RPC_server.shutdown local_server in
              let () = RPC_server_worker.stop rpc_process in
              Lwt.return_unit)
            rpc_servers
        in
        Lwt.return_unit)
  in
  let*! () = Event.(emit node_is_ready) () in
  let _ =
    Lwt_exit.register_clean_up_callback
      ~loc:__LOC__
      ~after:[rpc_downer]
      (fun exit_status ->
        let*! () = Event.(emit bye) exit_status in
        Tezos_base_unix.Internal_event_unix.close ())
  in
  Lwt.dont_wait
    (fun () ->
      let*! r = metrics_serve config.metrics_addr in
      match r with
      | Ok _ -> Lwt.return_unit
      | Error err ->
          Event.(emit metrics_ended (Format.asprintf "%a" pp_print_trace err)))
    (fun exn ->
      Event.(
        emit__dont_wait__use_with_care metrics_ended (Printexc.to_string exn))) ;
  Lwt_utils.never_ending ()

let process sandbox verbosity target singleprocess force_history_mode_switch
    args =
  let open Lwt_result_syntax in
  let verbosity =
    let open Internal_event in
    match verbosity with [] -> None | [_] -> Some Info | _ -> Some Debug
  in
  let main_promise =
    let cli_warnings = ref [] in
    let* config =
      Shared_arg.read_and_patch_config_file
        ~ignore_bootstrap_peers:
          (match sandbox with Some _ -> true | None -> false)
        ~emit:(fun event () ->
          cli_warnings := event :: !cli_warnings ;
          Lwt.return_unit)
        args
    in
    let* () =
      match sandbox with
      | Some _ when config.data_dir = Config_file.default_data_dir ->
          failwith "Cannot use default data directory while in sandbox mode"
      | _ -> return_unit
    in
    let* target =
      match target with
      | None -> return_none
      | Some s ->
          let l = String.split_on_char ',' s in
          Lwt.catch
            (fun () ->
              assert (Compare.List_length_with.(l = 2)) ;
              let target =
                match l with
                | [block_hash; level] ->
                    ( Block_hash.of_b58check_exn block_hash,
                      Int32.of_string level )
                | _ -> assert false
              in
              return_some target)
            (fun _ ->
              failwith
                "Failed to parse the provided target. A '<block_hash>,<level>' \
                 value was expected.")
    in
    Lwt_lock_file.try_with_lock
      ~when_locked:(fun () ->
        failwith "Data directory is locked by another process")
      ~filename:(Data_version.lock_file config.data_dir)
    @@ fun () ->
    Lwt.catch
      (fun () ->
        run
          ?sandbox
          ?verbosity
          ?target
          ~singleprocess
          ~force_history_mode_switch
          ~cli_warnings:!cli_warnings
          ~ignore_testchain_warning:args.enable_testchain
          config)
      (function exn -> fail_with_exn exn)
  in
  Lwt_main.run
    (let*! r = Lwt_exit.wrap_and_exit main_promise in
     match r with
     | Ok () ->
         let*! _ = Lwt_exit.exit_and_wait 0 in
         Lwt.return (`Ok ())
     | Error err ->
         let*! _ = Lwt_exit.exit_and_wait 1 in
         Lwt.return @@ `Error (false, Format.asprintf "%a" pp_print_trace err))

module Term = struct
  let verbosity =
    let open Cmdliner in
    let doc =
      "Increase log level. Using $(b,-v) is equivalent to using \
       $(b,TEZOS_LOG='* -> info'), and $(b,-vv) is equivalent to using \
       $(b,TEZOS_LOG='* -> debug')."
    in
    Arg.(
      value & flag_all & info ~docs:Shared_arg.Manpage.misc_section ~doc ["v"])

  let sandbox =
    let open Cmdliner in
    let doc =
      "Run the daemon in sandbox mode. P2P to non-localhost addresses are \
       disabled, and constants of the economic protocol can be altered with a \
       JSON file which overrides the $(b,genesis_parameters) field of the \
       network configuration (e.g. scripts/sandbox.json). $(b,IMPORTANT): \
       Using sandbox mode affects the node state and subsequent runs of Tezos \
       node must also use sandbox mode. In order to run the node in normal \
       mode afterwards, a full reset must be performed (by removing the node's \
       data directory)."
    in
    Arg.(
      value
      & opt (some non_dir_file) None
      & info
          ~docs:Shared_arg.Manpage.misc_section
          ~doc
          ~docv:"FILE.json"
          ["sandbox"])

  let target =
    let open Cmdliner in
    let doc =
      "When asked to take a block as a target, the daemon will only accept the \
       chains that contains that block and those that might reach it."
    in
    Arg.(
      value
      & opt (some string) None
      & info
          ~docs:Shared_arg.Manpage.misc_section
          ~doc
          ~docv:"<block_hash>,<level>"
          ["target"])

  let singleprocess =
    let open Cmdliner in
    let doc =
      "When enabled, it deactivates block validation using an external \
       process. Thus, the validation procedure is done in the same process as \
       the node and might not be responding when doing extensive I/Os."
    in
    Arg.(
      value & flag
      & info ~docs:Shared_arg.Manpage.misc_section ~doc ["singleprocess"])

  let force_history_mode_switch =
    let open Cmdliner in
    let doc =
      Format.sprintf
        "Forces the switch of history modes when a different history mode is \
         found between the written configuration and the given history mode.  \
         Warning: this option will modify the storage irremediably. Please \
         refer to the Tezos node documentation for more details."
    in
    Arg.(
      value & flag
      & info
          ~docs:Shared_arg.Manpage.misc_section
          ~doc
          ["force-history-mode-switch"])

  let term =
    Cmdliner.Term.(
      ret
        (const process $ sandbox $ verbosity $ target $ singleprocess
       $ force_history_mode_switch $ Shared_arg.Term.args))
end

module Manpage = struct
  let command_description =
    "The $(b,run) command is meant to run the Tezos node. Most of its command \
     line arguments corresponds to config file entries, and will have priority \
     over the latter if used."

  let description = [`S "DESCRIPTION"; `P command_description]

  let debug =
    let log_sections =
      String.concat
        " "
        (List.of_seq (Internal_event.get_registered_sections ()))
    in
    [
      `S "DEBUG";
      `P
        ("The environment variable $(b,TEZOS_LOG) is used to fine-tune what is \
          going to be logged. The syntax is \
          $(b,TEZOS_LOG='<section> -> <level> [ ; ...]') where section is one \
          of $(i," ^ log_sections
       ^ ") and level is one of $(i,fatal), $(i,error), $(i,warn), \
          $(i,notice), $(i,info) or $(i,debug). A $(b,*) can be used as a \
          wildcard in sections, i.e. $(b, node* -> debug). The rules are \
          matched left to right, therefore the leftmost rule is highest \
          priority .");
    ]

  let examples =
    [
      `S "EXAMPLES";
      `I
        ( "$(b,Run in sandbox mode listening to RPC commands at localhost port \
           8732)",
          "$(mname) run \
           --sandbox=src/proto_alpha/parameters/sandbox-parameters.json \
           --data-dir /custom/data/dir --rpc-addr localhost:8732" );
      `I ("$(b,Run a node that accepts network connections)", "$(mname) run");
    ]

  let man =
    description @ Shared_arg.Manpage.args @ debug @ examples
    @ Shared_arg.Manpage.bugs

  let info = Cmdliner.Cmd.info ~doc:"Run the Tezos node" ~man "run"
end

let cmd = Cmdliner.Cmd.v Manpage.info Term.term
