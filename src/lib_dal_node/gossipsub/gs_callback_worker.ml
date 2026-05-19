(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2018-2025 Nomadic Labs <contact@nomadic-labs.com> *)
(* SPDX-FileCopyrightText: 2023 Functori <contact@functori.com>              *)
(*                                                                           *)
(*****************************************************************************)

module Worker = Gs_interface.Worker_instance
open Gs_interface.Worker_instance
module Events = Gs_transport_connection_events

let gossipsub_worker_base_name = "dal_gossipsub"

type (_, _) loop = Loop : (unit, tztrace) loop

module Request : Worker_intf.REQUEST with type ('a, 'b) t = ('a, 'b) loop =
struct
  type ('a, 'b) t = ('a, 'b) loop

  type view = View : ('a, 'b) loop -> view

  let encoding =
    let open Data_encoding in
    conv (fun (View Loop) -> ()) (fun () -> View Loop) unit

  let pp ppf (View Loop) = Format.fprintf ppf "loop"

  let view msg = View msg
end

module Generic_name = struct
  type t = string

  let encoding = Data_encoding.string

  let pp = Format.pp_print_string

  let equal = String.equal
end

(** This worker pops and processes the items put by the gossipsub worker in the
    p2p output stream. The out messages are sent to the corresponding peers and
    the directives to the P2P layer to connect or disconnect peers are
    handled. *)
module P2p_callback_worker = struct
  module P2P_name : Tezos_base.Worker_intf.NAME with type t = string = struct
    include Generic_name

    let base = [gossipsub_worker_base_name; "P2p_worker"]
  end

  type 'a p2p_state = {
    gs_worker : Worker.t;
    p2p_layer :
      ( p2p_message,
        'a,
        Transport_layer_interface.Types.P2P.Metadata.Connection.t )
      P2p.t;
    log_sending_message : p2p_message -> bool;
    output_stream : p2p_output Stream.t;
  }

  module P2P_types = struct
    type state = S : 'a p2p_state -> state

    type parameters =
      | P : {
          gs_worker : Worker.t;
          p2p_layer :
            ( p2p_message,
              'a,
              Transport_layer_interface.Types.P2P.Metadata.Connection.t )
            P2p.t;
        }
          -> parameters
  end

  module P2p_worker =
    Tezos_workers.Worker.MakeSingle (P2P_name) (Request) (P2P_types)

  type p2p_worker = P2p_worker.callback P2p_worker.t

  type self = p2p_worker

  type launch_error = error trace

  (* Note: We don't check any peer_id associated to the [point] anymore because
     people frequently wipe/regenerate their peer identities while keeping the
     same IP addresses. The peer_id check, if enabled, would make Octez-p2p
     reject any other connection with a different identity. *)
  let try_connect gs_worker p2p_layer ~trusted point =
    let open Lwt_syntax in
    (* We don't wait for the promise to resolve here, because if the
     advertised peer is not reachable or is not responding, we might block
     until connection timeout is reached (we observed a timeout of 10
     seconds in some case). Blocking here means that processing of other
     messages from p2p_output_stream (including shards propagation) will
     be delayed. *)
    Lwt.dont_wait
      (fun () ->
        let* (result : _ P2p.connection tzresult) =
          P2p.connect ~trusted p2p_layer point
        in
        Result.iter_error
          (fun _ -> Worker.set_unreachable_point gs_worker point)
          result ;
        return_unit)
      (fun exn ->
        Format.eprintf
          "Warning: got an exception while trying to connect to %a: %s@."
          Point.pp
          point
          (Printexc.to_string exn))
    |> return

  (* Body of the p2p output handler, parameterised by state. This is the
     work done per item popped from the output stream. Extracted so it
     can be invoked from both [on_request] (which has [self]) and the
     additional [sender_fiber]s spawned in [on_launch] (which only have
     the state value, because [P2p_worker.state self] is not valid until
     [on_launch] returns). *)
  let handle_p2p_output_for_state (type a) (state : a p2p_state) p2p_output =
    let open Lwt_syntax in
    let* r =
      match p2p_output with
      | Worker.Out_message {to_peer; p2p_message} -> (
          let conn =
            P2p.find_connection_by_peer_id state.p2p_layer to_peer.peer_id
          in
          match conn with
          | None ->
              (* This could happen when the peer is disconnected or the
                 connection is accepted but not running (authenticated) yet. *)
              Events.(emit no_connection_for_peer to_peer.peer_id)
          | Some conn -> (
              let* (res : unit tzresult) =
                let* () =
                  if state.log_sending_message p2p_message then
                    Events.(
                      emit send_p2p_message (to_peer.peer_id, p2p_message))
                  else return_unit
                in
                P2p.send state.p2p_layer conn p2p_message
              in
              match res with
              | Ok () -> return_unit
              | Error err ->
                  Events.(emit send_p2p_message_failed (to_peer.peer_id, err))))
      | Disconnect {peer} ->
          P2p.find_connection_by_peer_id state.p2p_layer peer.peer_id
          |> Option.iter_s
               (P2p.disconnect
                  ~reason:"disconnected by Gossipsub"
                  state.p2p_layer)
      | Connect {peer; origin} ->
          let trusted = origin = Trusted in
          let Types.Peer.{maybe_reachable_point; _} = peer in
          try_connect
            ~trusted
            state.gs_worker
            state.p2p_layer
            maybe_reachable_point
      | Connect_point {point} ->
          try_connect state.gs_worker state.p2p_layer point ~trusted:false
      | Forget _ -> return_unit
      | Kick {peer} ->
          P2p.pool state.p2p_layer
          |> Option.iter_s (fun pool -> P2p_pool.Peers.ban pool peer.peer_id)
    in
    Lwt_result_syntax.return r

  (* P2P worker main loop *)
  let handle_p2p_output self p2p_output =
    let (S state) = P2p_worker.state self in
    handle_p2p_output_for_state state p2p_output

  (* Number of additional sender fibers spawned alongside the worker's own
     loop. Adding N fibers gives N + 1 concurrent consumers of the shared
     output stream.

     TEMPORARILY DISABLED (set to 0): the underlying [Lwt_stream] backing
     [Worker.Stream] is not designed for multiple concurrent consumers
     (calls to [Lwt_stream.get] from several fibers are unsafe and can
     silently drop items). Slot-attestation regression observed on this
     branch is consistent with that failure mode. To re-enable parallel
     broadcasting, we need either:
       - a multi-consumer-safe queue at the gossipsub library level, or
       - a single dispatcher fiber that fans out items to a worker pool. *)
  let additional_sender_fibers = 0

  let sender_fiber (type a) (state : a p2p_state) =
    let open Lwt_syntax in
    let rec loop () =
      let* p2p_output = Worker.Stream.pop state.output_stream in
      let* (_ : (unit, _) result) =
        Lwt.catch
          (fun () -> handle_p2p_output_for_state state p2p_output)
          (fun exn ->
            Format.eprintf
              "Warning: exception in p2p output sender fiber: %s@."
              (Printexc.to_string exn) ;
            Lwt_result_syntax.return_unit)
      in
      loop ()
    in
    loop ()

  let on_launch (_self : self) _ (P2P_types.P {gs_worker; p2p_layer}) :
      (P2P_types.state, launch_error) result Lwt.t =
    (* Only log sending of GS control messages  *)
    let log_sending_message = function
      | Message_with_header _ -> false
      | _ -> true
    in
    let output_stream = Worker.p2p_output_stream gs_worker in
    let state = {gs_worker; p2p_layer; log_sending_message; output_stream} in
    (* Spawn additional sender fibers competing for the shared output stream.
       Lwt.async detaches them from the worker's lifecycle: they keep running
       until the process exits. The fibers take the state value directly
       rather than [P2p_worker.state self], because the latter is only valid
       after [on_launch] returns. *)
    for _ = 1 to additional_sender_fibers do
      Lwt.async (fun () -> sender_fiber state)
    done ;
    Lwt.return_ok (P2P_types.S state)

  let on_request : type res err.
      self -> (res, err) Request.t -> (res, err) result Lwt.t =
   fun self Loop ->
    let open Lwt_result_syntax in
    let (S state) = P2p_worker.state self in
    let*! p2p_output = Worker.Stream.pop state.output_stream in
    handle_p2p_output self p2p_output

  let on_no_request _ = Lwt.return_unit

  let on_close _ = Lwt.return_unit

  let on_error : type res err.
      self ->
      _ ->
      (res, err) Request.t ->
      err ->
      [`Continue | `Shutdown] tzresult Lwt.t =
   fun _self _ Loop error -> Lwt.return_error error

  let on_completion _ _ _ _ = Lwt.return_unit
end

(** Application-specific peer scoring (gossipsub P5).

    Samples the per-peer writer queue length periodically; a peer whose
    queue is consistently above [saturation_threshold] receives a negative
    application score, which (combined with [app_specific_weight = 10] and
    [publish_threshold = 0]) excludes it from our publishes.

    The mechanism is fail-soft: a peer that briefly saturates gets a small
    negative score and quickly recovers as the score is decayed by
    gossipsub's heartbeat. Only sustained saturation results in exclusion.

    Tunables (constants below) were chosen to be conservative on first
    pass; they may need to be adjusted after observing testnet behavior. *)
module Peer_scorer = struct
  (* A sample is counted as "saturated" when EITHER the writer pipe peak
     OR the I/O scheduler write queue depth exceeds this threshold.

     The writer pipe (counted in messages) and the scheduler queue
     (counted in byte-chunks) live at adjacent layers: messages pushed to
     the writer pipe are eventually serialised into encrypted chunks
     that go to the scheduler queue. On a slow peer the scheduler queue
     is the layer that accumulates -- the writer pipe drains into it
     promptly. Threshold value 300 was chosen after observing that
     normal bursty traffic produces writer-pipe peaks up to ~640 items;
     300 catches sustained queueing on either layer. *)
  let saturation_threshold = 300

  (* Seconds between samples. *)
  let sample_interval_s = 1.0

  (* Number of samples per scoring window. A score is submitted to the
     gossipsub worker once per window. *)
  let window_size = 30

  (* Multiplier applied to the saturation fraction to obtain the score
     submitted to gossipsub. With [app_specific_weight = 10], a fully
     saturated peer (fraction = 1.0) contributes -1000 to its total
     peer score, well below [publish_threshold = 0]. *)
  let score_weight = 100.0

  type peer_state = {
    mutable near_cap_count : int;
    mutable total_samples : int;
    mutable last_write_peak : int;
        (* Highest [write_peak] seen for this peer across the samples in the
           current window. Reset with the other counters. Reported in the
           [peer_app_score] event so we can observe whether the scorer is
           firing on the right signal. *)
  }

  (* [run ~gs_worker ~p2p_layer] starts the scoring loop. Detached;
     intended to be launched once at node startup. *)
  let run ~gs_worker ~p2p_layer =
    let states : (P2p_peer.Id.t, peer_state) Stdlib.Hashtbl.t =
      Stdlib.Hashtbl.create 100
    in
    let get_or_create peer_id =
      match Stdlib.Hashtbl.find_opt states peer_id with
      | Some s -> s
      | None ->
          let s =
            {near_cap_count = 0; total_samples = 0; last_write_peak = 0}
          in
          Stdlib.Hashtbl.add states peer_id s ;
          s
    in
    (* Same construction as [Gs_transport_connection.peer_of_connection],
       inlined here to avoid a module dependency cycle. *)
    let peer_of_connection conn =
      let open Types.P2P.Metadata.Connection in
      let {P2p_connection.Info.peer_id; id_point; remote_metadata; _} =
        P2p.connection_info p2p_layer conn
      in
      let default_port =
        Transport_layer_default_parameters.P2p_config.listening_port
      in
      let addr =
        Option.value remote_metadata.advertised_net_addr ~default:(fst id_point)
      in
      let port =
        Option.value remote_metadata.advertised_net_port ~default:default_port
      in
      Types.Peer.{peer_id; maybe_reachable_point = (addr, port)}
    in
    let sample () =
      let seen = Stdlib.Hashtbl.create 100 in
      P2p.iter_connections p2p_layer (fun peer_id conn ->
          Stdlib.Hashtbl.replace seen peer_id () ;
          (* [connection_queue_sizes] reports two signals:
             - [write_peak]: highest writer-pipe length since the last
               sample (read-and-reset). Captures bursts that drained
               within the 1-second sampling window.
             - [sched_write]: current depth of the underlying I/O
               scheduler queue. This is the layer that accumulates on a
               slow peer: the writer pipe drains into it promptly, but
               the OS socket can't flush fast enough.
             We take [max] of the two as the saturation signal. *)
          let s = P2p.connection_queue_sizes p2p_layer conn in
          let saturation_signal =
            max s.P2p_socket.write_peak s.P2p_socket.sched_write
          in
          let saturated = saturation_signal >= saturation_threshold in
          let state = get_or_create peer_id in
          if saturated then state.near_cap_count <- state.near_cap_count + 1 ;
          state.total_samples <- state.total_samples + 1 ;
          state.last_write_peak <- max state.last_write_peak saturation_signal ;
          if state.total_samples >= window_size then (
            let fraction =
              float_of_int state.near_cap_count
              /. float_of_int state.total_samples
            in
            let score = -.score_weight *. fraction in
            let gs_peer = peer_of_connection conn in
            let max_write_peak = state.last_write_peak in
            Worker.app_input
              gs_worker
              (Set_application_score {peer = gs_peer; score}) ;
            Lwt.dont_wait
              (fun () ->
                Events.(
                  emit peer_app_score (peer_id, score, fraction, max_write_peak)))
              (fun _ -> ()) ;
            state.near_cap_count <- 0 ;
            state.total_samples <- 0 ;
            state.last_write_peak <- 0)) ;
      (* Drop entries for peers that are no longer connected, to bound
         the hashtable. *)
      Stdlib.Hashtbl.filter_map_inplace
        (fun peer_id state ->
          if Stdlib.Hashtbl.mem seen peer_id then Some state else None)
        states
    in
    let rec loop () =
      let open Lwt_syntax in
      let* () = Lwt_unix.sleep sample_interval_s in
      let* () =
        Lwt.catch
          (fun () ->
            sample () ;
            Lwt.return_unit)
          (fun exn ->
            Format.eprintf
              "Warning: exception in peer scorer: %s@."
              (Printexc.to_string exn) ;
            Lwt.return_unit)
      in
      loop ()
    in
    Lwt.async (fun () -> loop ())
end

type t = P2p_callback_worker.p2p_worker

let create gs_worker p2p_layer =
  let table =
    P2p_callback_worker.P2p_worker.create_table
      (Callback
         (fun () ->
           Lwt.return
             (P2p_callback_worker.P2p_worker.Any_request
                (Loop, {P2p_callback_worker.P2p_worker.scope = None}))))
  in
  let worker =
    P2p_callback_worker.P2p_worker.launch
      table
      "P2P_gs_worker"
      (P2p_callback_worker.P2P_types.P {gs_worker; p2p_layer})
      (module P2p_callback_worker)
  in
  (* Start the peer scorer alongside the worker. It feeds per-peer
     application scores back to the gossipsub worker via app_input. *)
  Peer_scorer.run ~gs_worker ~p2p_layer ;
  worker

let shutdown = P2p_callback_worker.P2p_worker.shutdown
