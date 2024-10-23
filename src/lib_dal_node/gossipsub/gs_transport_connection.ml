(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2023 Nomadic Labs, <contact@nomadic-labs.com>               *)
(* Copyright (c) 2023 Functori,     <contact@functori.com>                   *)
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

module Worker = Gs_interface.Worker_instance
open Gs_interface.Worker_instance

module Events = struct
  include Internal_event.Simple

  let section = ["gossipsub"; "transport"; "event"]

  let prefix =
    let prefix = String.concat "_" section in
    fun s -> prefix ^ "-" ^ s

  let no_connection_for_peer =
    declare_1
      ~section
      ~name:(prefix "no_connection_for_peer")
      ~msg:"No running connection found for peer {peer}"
      ~level:Notice
      ~pp1:P2p_peer.Id.pp
      ("peer", P2p_peer.Id.encoding)

  let message_notified_to_app =
    declare_1
      ~section
      ~name:(prefix "message_notified_to_app")
      ~msg:"Successfully notified message id {message_id} to the application"
      ~level:Info
      ~pp1:Worker.GS.Message_id.pp
      ("message_id", Types.Message_id.encoding)

  let app_message_callback_failed =
    declare_2
      ~section
      ~name:(prefix "app_message_callback_failed")
      ~msg:"Callback failed for message id {message_id}. Failure is {failure}"
      ~level:Warning
      ~pp1:Worker.GS.Message_id.pp
      ~pp2:pp_print_trace
      ("message_id", Types.Message_id.encoding)
      ("failure", trace_encoding)

  let send_p2p_message_failed =
    declare_2
      ~section
      ~name:(prefix "p2p_send_failed")
      ~msg:"Sending P2P message to {peer} failed with error {failure}"
      ~level:Warning
      ~pp1:P2p_peer.Id.pp
      ~pp2:pp_print_trace
      ("peer", P2p_peer.Id.encoding)
      ("failure", trace_encoding)

  let send_p2p_message =
    declare_2
      ~section
      ~name:(prefix "p2p_send")
      ~msg:"Sending to {peer} P2P message {message}"
      ~level:Debug
      ~pp1:P2p_peer.Id.pp
      ~pp2:Transport_layer_interface.pp_p2p_message
      ("peer", P2p_peer.Id.encoding)
      ("message", Transport_layer_interface.p2p_message_encoding)
end

module View = struct
  [@@@warning "-32"]

  module LRU =
    Aches.Vache.Map (Aches.Vache.LRU_Precise) (Aches.Vache.Strong)
      (P2p_point.Id)
  module P2p_point_id_set = Set.Make (P2p_point.Id)

  (* From this view we will be able to extract metrics. *)
  type data = {
    connection_started : Ptime.t option;
    connection_ended : Ptime.t option;
    advertisement_counter : int;
    known_valid : bool;
    advertisers : P2p_point_id_set.t;
  }

  (* Using an LRU ensures this view will be bounded. *)
  type t = {advertised : data LRU.t}

  let create ?(lru_size = 1_000) () = {advertised = LRU.create lru_size}

  let on_advertised_peer t ~from ~peer =
    let record =
      match LRU.find_opt t.advertised peer with
      | None ->
          {
            connection_started = None;
            connection_ended = None;
            advertisement_counter = 1;
            known_valid = false;
            advertisers = P2p_point_id_set.singleton from;
          }
      | Some record ->
          {
            record with
            advertisement_counter = record.advertisement_counter + 1;
            advertisers = P2p_point_id_set.add from record.advertisers;
          }
    in
    LRU.replace t.advertised peer record

  let on_connected t peer =
    let record =
      match LRU.find_opt t.advertised peer with
      | None ->
          (* This may happen if we connect to a peer proactively that
             was not advertised by the bootstrap peer. *)
          {
            connection_started = Some (Ptime_clock.now ());
            connection_ended = None;
            advertisement_counter = 0;
            known_valid = true;
            advertisers = P2p_point_id_set.empty;
          }
          (* Could be possible if we connect to a peer not advertised *)
      | Some record -> {record with known_valid = true}
    in
    LRU.replace t.advertised peer record

  let on_disconnection t peer =
    let record =
      match LRU.find_opt t.advertised peer with
      | None ->
          (* This is weird, maybe we should warn there is a broken
             invariant. We will the record to make this behaviour
             easily observable. *)
          {
            connection_started = None;
            connection_ended = Some (Ptime_clock.now ());
            advertisement_counter = 0;
            known_valid = false;
            advertisers = P2p_point_id_set.empty;
          }
      | Some record ->
          {record with connection_ended = Some (Ptime_clock.now ())}
    in
    LRU.replace t.advertised peer record
end

(** This handler forwards information about connections established by the P2P
    layer to the Gossipsub worker.

    Note that, a connection is considered [outbound] only if we initiated it and
    we trust the point or the peer we are connecting to. Consequently, PX peers
    are not considered outgoing connections by default, as they are not trusted
    unless explicitly specified otherwise.

    Indeed, Gossipsub tries to maintain a threshold of outbound connections per
    topic. So, we don't automatically set connections we initiate to PX peers as
    outbound to avoid possible love bombing attacks. The Rust version also
    implements a way to mitigate this risk, but not the Go implementation.
*)
let new_connections_handler gs_worker p2p_layer peer_id conn =
  let P2p_connection.Info.{id_point = addr, port_opt; remote_socket_port; _} =
    P2p.connection_info p2p_layer conn
  in
  let Types.P2P.Metadata.Connection.{is_bootstrap_peer = bootstrap; _} =
    P2p.connection_remote_metadata p2p_layer conn
  in
  let pool_opt = P2p.pool p2p_layer in
  let fold_pool_opt f arg =
    Option.fold
      pool_opt
      ~none:true (* It doesn't matter in fake networks where pool is None *)
      ~some:(fun pool -> f pool arg)
  in
  let advertised_point =
    match port_opt with
    | None -> (addr, 11732) (* FIXME: TODO *)
    | Some port -> (addr, port)
  in
  let connection_point = Some (addr, remote_socket_port) in
  let trusted_peer = fold_pool_opt P2p_pool.Peers.get_trusted peer_id in
  let trusted_point =
    Option.fold port_opt ~none:false ~some:(fun port ->
        fold_pool_opt P2p_pool.Points.get_trusted (addr, port))
  in
  let trusted = trusted_peer || trusted_point in
  (* TODO: https://gitlab.com/tezos/tezos/-/issues/5584

     Add the ability to have direct peers. *)
  let direct = false in
  let peer = Types.Connection.{peer_id; connection_point; advertised_point} in
  Worker.(
    New_connection {peer; direct; trusted; bootstrap} |> p2p_input gs_worker)

(** This handler forwards information about P2P disconnections to the Gossipsub
    worker. *)
let disconnections_handler gs_worker peer_id =
  let open GS.Introspection in
  (* When this callback is called, we only have the [peer_id] and not
     the full [peer_id].

     It can be reconstructed in many ways:

     - We could do it via the octez-p2p

     - We can find it in the automaton state (choosen option)

     Last option does not have the good complexity but is simple enough.
  *)
  let view = Worker.state gs_worker in
  let {connections; _} = view in
  (* Complexity is wrong, but the number of connections should not be
     too large, so it should be ok in practice. *)
  let bindings = Connections.bindings connections in
  let value =
    List.find_opt
      (fun (peer, _) -> P2p_peer.Id.equal peer.Types.Peer.peer_id peer_id)
      bindings
  in
  match value with
  | None -> (* Something is off, we should log something probably. *) ()
  | Some (peer, _) -> Worker.(Disconnection {peer} |> p2p_input gs_worker)

let try_connect_point ?expected_peer_id p2p_layer point =
  let open Lwt_syntax in
  match P2p.pool p2p_layer with
  | None -> return_unit
  | Some pool ->
      if Option.is_some @@ P2p_pool.Connection.find_by_point pool point then
        return_unit (* already connected. *)
      else
        (* We don't wait for the promise to resolve here, because if the
           advertised peer is not reachable or is not responding, we might block
           until connection timeout is reached (we observed a timeout of 10
           seconds in some case). Blocking here means that processing of other
           messages from p2p_output_stream (including shards propagation) will
           be delayed. *)
        Lwt.dont_wait
          (fun () ->
            let* (_ : _ P2p.connection tzresult) =
              P2p.connect ?expected_peer_id p2p_layer point
            in
            return_unit)
          (fun exn ->
            Format.eprintf
              "Warning: got an exception while trying to connect to %a: %s@."
              Point.pp
              point
              (Printexc.to_string exn))
        |> return

let try_connect p2p_layer ~px_peer ~origin:_ =
  let open Lwt_syntax in
  (* FIXME: https://gitlab.com/tezos/tezos/-/issues/5799

     We may have an issue as described by the following scenario:
     - A legit pair [(point, peer)] is already known by P2P, but the remote
     peer is disconnected for some reason;
     - Some (malicious) peer advertises a fake px_peer [(point, peer')], where
     [peer'] is not the real peer id associated to the [point];
     - We try to connect to [point], setting at the same time that [peer']
     is the expected peer id for this point;
     - The connection fails, but the old (correct) association [(point,
     peer)] is lost.

     We may want to revert [peer'] association to [point]. But we sill have
     an issue in case [(point, peer)] is actually the fake info and [(point,
     peer')] the legit association but the node is disconnected when trying
     to connect to it.

     This implementation will be hardened once we add the notion of "signed
     records" found, e.g., in Rust version, to check that the advertised
     (peer, point) pair alongside a timestamp are not faked. *)
  let Types.Connection.{advertised_point; connection_point = _; peer_id} =
    px_peer
  in
  let* () =
    try_connect_point ~expected_peer_id:peer_id p2p_layer advertised_point
  in
  return_unit

(** This handler pops and processes the items put by the worker in the p2p
    output stream. The out messages are sent to the corresponding peers and the
    directives to the P2P layer to connect or disconnect peers are handled. *)
let gs_worker_p2p_output_handler gs_worker p2p_layer =
  let open Lwt_syntax in
  (* only log sending of GS control messages  *)
  let log_sending_message = function
    | Message_with_header _ -> false
    | _ -> true
  in
  let rec loop output_stream =
    let* p2p_output = Worker.Stream.pop output_stream in
    let* () =
      match p2p_output with
      | Worker.Out_message {to_peer; p2p_message} -> (
          let conn = P2p.find_connection_by_peer_id p2p_layer to_peer.peer_id in
          match conn with
          | None ->
              (* This could happen when the peer is disconnected or the
                 connection is accepted but not running (authenticated) yet. *)
              (* TODO: https://gitlab.com/tezos/tezos/-/issues/5649

                 Are there weird cases in which there is no connection
                 associated to the peer, but the peer is still registered as
                 connected on the GS side? *)
              Events.(emit no_connection_for_peer to_peer.peer_id)
          | Some conn -> (
              let* (res : unit tzresult) =
                let* () =
                  if log_sending_message p2p_message then
                    Events.(
                      emit send_p2p_message (to_peer.peer_id, p2p_message))
                  else return_unit
                in
                P2p.send p2p_layer conn p2p_message
              in
              match res with
              | Ok () -> return_unit
              | Error err ->
                  Events.(emit send_p2p_message_failed (to_peer.peer_id, err))))
      | Disconnect {peer} ->
          P2p.find_connection_by_peer_id p2p_layer peer.peer_id
          |> Option.iter_s
               (P2p.disconnect ~reason:"disconnected by Gossipsub" p2p_layer)
      | Connect {peer; origin} -> try_connect p2p_layer ~px_peer:peer ~origin
      | Connect_point {point} -> try_connect_point p2p_layer point
      | Forget _ -> return_unit
      | Kick {peer} ->
          P2p.pool p2p_layer
          |> Option.iter_s (fun pool -> P2p_pool.Peers.ban pool peer.peer_id)
    in
    loop output_stream
  in
  Worker.p2p_output_stream gs_worker |> loop

(** This handler forwards p2p messages received via Octez p2p to the Gossipsub
    worker. *)
let transport_layer_inputs_handler gs_worker p2p_layer =
  let open Lwt_syntax in
  let rec loop () =
    let* conn, msg = P2p.recv_any p2p_layer in
    let {
      P2p_connection.Info.peer_id = from_peer;
      id_point;
      remote_socket_port;
      _;
    } =
      P2p.connection_info p2p_layer conn
    in
    let advertised_point =
      match id_point with
      | addr, Some port -> (addr, port)
      | addr, None -> (addr, 11732)
      (* FIXME: find the port number or why it is NONE *)
    in
    let connection_point = Some (fst id_point, remote_socket_port) in
    let from_peer =
      Types.Connection.{peer_id = from_peer; advertised_point; connection_point}
    in
    Worker.(In_message {from_peer; p2p_message = msg} |> p2p_input gs_worker) ;
    loop ()
  in
  loop ()

(** This loop pops messages from application output stream and calls the given
    [app_messages_callback] on them. *)
let app_messages_handler gs_worker ~app_messages_callback =
  let open Lwt_syntax in
  let rec loop app_output_stream =
    let* Worker.{message; message_id; topic = _} =
      Worker.Stream.pop app_output_stream
    in
    let* res = app_messages_callback message message_id in
    let* () =
      match res with
      | Ok () -> Events.(emit message_notified_to_app message_id)
      | Error err -> Events.(emit app_message_callback_failed (message_id, err))
    in
    loop app_output_stream
  in
  Worker.app_output_stream gs_worker |> loop

let activate gs_worker p2p_layer ~app_messages_callback =
  (* Register a handler to notify new P2P connections to GS. *)
  let () =
    new_connections_handler gs_worker p2p_layer
    |> P2p.on_new_connection p2p_layer
  in
  (* Register a handler to notify P2P disconnections to GS. *)
  let () = disconnections_handler gs_worker |> P2p.on_disconnection p2p_layer in
  Lwt.join
    [
      gs_worker_p2p_output_handler gs_worker p2p_layer;
      transport_layer_inputs_handler gs_worker p2p_layer;
      app_messages_handler gs_worker ~app_messages_callback;
    ]
