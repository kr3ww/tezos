(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

open Agnostic_baker_errors

type process = {thread : int Lwt.t; cancel : int Lwt.u}

type baker = {protocol_hash : Protocol_hash.t; process : process}

(** [spawn_baker protocol_hash] spawns a baker for the given [protocol_hash]. *)
let spawn_baker protocol_hash =
  let open Lwt_result_syntax in
  (* let*! () = Agnostic_baker_events.(emit starting_baker) protocol_hash in *)
  let cancel_promise, cancel_wakener = Lwt.wait () in
  let new_baker_thread =
    match Protocol_plugin.find_agnostic_baker_plugin protocol_hash with
    | Some (module Agnostic_baker_plugin) ->
        Agnostic_baker_plugin.run_baker_binary ~cancel_promise
    | None -> assert false
  in
  let new_process = {thread = new_baker_thread; cancel = cancel_wakener} in
  return {protocol_hash; process = new_process}

type 'a state = {node_endpoint : string; mutable current_baker : baker option}

type 'a t = 'a state

(** [monitor_heads ~node_addr] creates a stream which returns the data
    of the heads of the current network; this information is received
    from the RPC calls at the endpoint given by [~node_addr]. *)
let monitor_heads ~node_addr =
  let open Lwt_result_syntax in
  let uri = Format.sprintf "%s/monitor/heads/main" node_addr in
  let* _, body = Rpc_services.request_uri ~node_addr ~uri in
  let cohttp_stream = Cohttp_lwt.Body.to_stream body in
  let buffer = Buffer.create 2048 in
  let stream, push = Lwt_stream.create () in
  let on_chunk v = push (Some v) and on_close () = push None in
  let rec loop () =
    let*! v = Lwt_stream.get cohttp_stream in
    match v with
    | None ->
        on_close () ;
        Lwt.return_unit
    | Some chunk ->
        Buffer.add_string buffer chunk ;
        let data = Buffer.contents buffer in
        Buffer.reset buffer ;
        on_chunk data ;
        loop ()
  in
  ignore (loop () : unit Lwt.t) ;
  return stream

(** [hot_swap_baker ~state ~next_protocol_hash] performs a swap in the current
    [~state] of the agnostic baker, exchanging the current baker with the one
    corresponding to [~next_protocol_hash]. This is done by shutting down the
    current baking process and starting the new one. *)
let hot_swap_baker ~state ~next_protocol_hash =
  let open Lwt_result_syntax in
  match state.current_baker with
  | None -> tzfail Missing_current_baker
  | Some current_baker ->
      let next_proto_status = Parameters.protocol_status next_protocol_hash in
      let*! () =
        Agnostic_baker_events.(emit protocol_encountered)
          (next_proto_status, next_protocol_hash)
      in
      (* Shutdown previous baker *)
      Lwt.wakeup current_baker.process.cancel 0 ;
      (* Start a new baker *)
      let* new_baker = spawn_baker next_protocol_hash in
      state.current_baker <- Some new_baker ;
      return_unit

(** [monitor_voting_periods ~state head_stream] creates a process which listens
    to the [head_stream] stream (which returns the data of the heads of the network
    chain) in order to know when to "hot swap" (fork) the current protocol baking
    binary with the one associated with the next protocol. *)
let monitor_voting_periods ~state head_stream =
  let open Lwt_result_syntax in
  let node_addr = state.node_endpoint in
  let rec loop () =
    let*! v = Lwt_stream.get head_stream in
    match v with
    | Some _tick ->
        let* period_kind, remaining =
          Rpc_services.get_current_period ~node_addr
        in
        let*! () =
          Agnostic_baker_events.(emit period_status) (period_kind, remaining)
        in
        let* next_protocol_hash =
          Rpc_services.get_next_protocol_hash ~node_addr
        in
        let* current_protocol_hash =
          match state.current_baker with
          | None -> tzfail Missing_current_baker
          | Some v -> return v.protocol_hash
        in
        let* () =
          if not (Protocol_hash.equal current_protocol_hash next_protocol_hash)
          then hot_swap_baker ~state ~next_protocol_hash
          else return_unit
        in
        loop ()
    | None -> return_unit
  in
  let* () = loop () in
  return_unit

(** [may_start_initial_baker state] aims to start the baker associated
    to the current protocol. If the protocol is considered as [frozen] (not
    [active] anymore), and there is thus no actual baker binary anymore, the
    initial phase consists in waiting until an [active] protocol is observed on
    monitored heads function. *)
let may_start_initial_baker state =
  let open Lwt_result_syntax in
  let*! () = Agnostic_baker_events.(emit experimental_binary) () in
  let rec may_start ?last_known_proto ~head_stream () =
    let* protocol_hash =
      Rpc_services.get_next_protocol_hash ~node_addr:state.node_endpoint
    in
    let proto_status = Parameters.protocol_status protocol_hash in
    let*! () =
      match last_known_proto with
      | None -> Lwt.return_unit
      | Some h ->
          if not (Protocol_hash.equal h protocol_hash) then
            Agnostic_baker_events.(emit protocol_encountered)
              (proto_status, protocol_hash)
          else Lwt.return_unit
    in
    match proto_status with
    | Active ->
        let* new_baker = spawn_baker protocol_hash in
        state.current_baker <- Some new_baker ;
        return_unit
    | Frozen -> (
        let* head_stream =
          match head_stream with
          | Some v -> return v
          | None ->
              let*! () =
                Agnostic_baker_events.(emit protocol_encountered)
                  (proto_status, protocol_hash)
              in
              let*! () =
                Agnostic_baker_events.(emit waiting_for_active_protocol) ()
              in
              monitor_heads ~node_addr:state.node_endpoint
        in
        let*! v = Lwt_stream.get head_stream in
        match v with
        | Some _tick ->
            may_start
              ~last_known_proto:protocol_hash
              ~head_stream:(Some head_stream)
              ()
        | None -> tzfail Lost_node_connection)
  in
  may_start ~head_stream:None ()

let create ~node_endpoint = {node_endpoint; current_baker = None}

let run state =
  let open Lwt_result_syntax in
  let node_addr = state.node_endpoint in
  let*! () = Agnostic_baker_events.(emit starting_daemon) () in
  let _ccid =
    Lwt_exit.register_clean_up_callback ~loc:__LOC__ (fun _ ->
        let*! () = Agnostic_baker_events.(emit stopping_daemon) () in
        Lwt.return_unit)
  in
  let* () = may_start_initial_baker state in
  let* _protocol_proposal = Rpc_services.get_current_proposal ~node_addr in
  let* head_stream = monitor_heads ~node_addr in
  (* Monitoring voting periods through heads monitoring to avoid
     missing UAUs. *)
  let* () = monitor_voting_periods ~state head_stream in
  return_unit
