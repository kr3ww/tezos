(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

type rpc_server_kind =
  | Local_rpc_server of RPC_server.server list
  | External_rpc_server of {
      watchdog_process : External_watchdog.Process.t;
      rpc_servers :
        (RPC_server.server
        * string (* comm_socket_path used to communicate with the rpc_process *))
        list;
    }
  | No_server

(* Directory *)

let build_rpc_directory _cctxt =
  let dir : unit Tezos_rpc.Directory.t ref = ref Tezos_rpc.Directory.empty in
  let _merge d = dir := Tezos_rpc.Directory.merge !dir d in
  let _register0 s f =
    dir := Tezos_rpc.Directory.register !dir s (fun () p q -> f p q)
  in
  (* merge *)
  (*   (Protocol_directory.build_rpc_directory *)
  (*      (Block_validator.running_worker ()) *)
  (*      node.store) ; *)
  (* merge *)
  (*   (Monitor_directory.build_rpc_directory *)
  (*      node.validator *)
  (*      node.mainchain_validator) ; *)
  (* merge (Injection_directory.build_rpc_directory node.validator) ; *)
  (* merge (Chain_directory.build_rpc_directory node.validator) ; *)
  (* merge (P2p_directory.build_rpc_directory node.p2p) ; *)
  (* merge (Worker_directory.build_rpc_directory node.store) ; *)
  (* merge (Stat_directory.rpc_directory ()) ; *)
  (* merge *)
  (*   (Config_directory.build_rpc_directory *)
  (*      ~user_activated_upgrades:node.user_activated_upgrades *)
  (*      ~user_activated_protocol_overrides:node.user_activated_protocol_overrides *)
  (*      ~dal_config:node.dal_config *)
  (*      ~mainchain_validator:node.mainchain_validator *)
  (*      node.store) ; *)
  (* merge (Version_directory.rpc_directory node_version) ; *)
  (* merge (Health_directory.build_rpc_directory ()) ; *)
  (* merge (Tezos_profiler_unix.Profiler_directory.build_rpc_directory ()) ; *)
  (* register0 Tezos_rpc.Service.error_service (fun () () -> *)
  (*     Lwt.return_ok (Data_encoding.Json.schema Error_monad.error_encoding)) ; *)
  (* merge (Bls_directory.build_rpc_directory ()) ; *)
  !dir

let build_node_directory _config _dir = assert false
(* Tezos_rpc.Directory.register0 dir Node_services.S.config (fun () () -> *)
(*     Lwt.return_ok config) *)

let describe_directory dir =
  Tezos_rpc.Directory.register_describe_directory_service
    dir
    Tezos_rpc.Service.description_service

(* *)

let init (config : Config.t) cctxt =
  let open Lwt_result_syntax in
  (* Start local RPC server (handled by the node main process) only
     when at least one local listen addr is given. *)
  (* let node_version = Node.get_version node in *)
  let dir = build_rpc_directory cctxt in
  let dir = build_node_directory config dir in
  let _dir =
    Tezos_rpc.Directory.register_describe_directory_service
      dir
      Tezos_rpc.Service.description_service
  in
  let* local_rpc_server =
    (* if config.rpc.listen_addrs = [] then return No_server else *)
    assert false
    (* let* middleware = *)
    (*   if config.rpc.enable_http_cache_headers then *)
    (*     let*! () = Event.(emit enable_http_cache_headers_for_local ()) in *)

    (*     let http_cache_headers_middleware = *)
    (*       let Http_cache_headers. *)
    (*             {get_estimated_time_to_next_level; get_block_hash} = *)
    (*         Node.http_cache_header_tools node *)
    (*       in *)
    (*       RPC_middleware.Http_cache_headers.make *)
    (*         ~get_estimated_time_to_next_level *)
    (*         ~get_block_hash *)
    (*     in *)
    (*     return_some http_cache_headers_middleware *)
    (*   else return_none *)
    (* in *)
    (* init_local_rpc_server ?middleware config dir *)
  in
  (* Start RPC process only when at least one listen addr is given. *)
  let* rpc_server =
    (* if config.rpc.external_listen_addrs = [] then *) return No_server
    (* else *)
    (* Starts the node's local RPC server that aims to handle the
         RPCs forwarded by the rpc_process, if they cannot be
         processed by the rpc_process itself. *)
    (* init_external_rpc_server config node_version dir internal_events *)
    (* todo *)
    (* assert false *)
  in
  return (local_rpc_server :: [rpc_server])

let shutdown = function No_server -> assert false | _ -> assert false
