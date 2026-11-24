(*****************************************************************************)
(*                                                                           *)
(* Open Source License                                                       *)
(* Copyright (c) 2020-2022 Nomadic Labs, <contact@nomadic-labs.com>          *)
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

(* Testing
   -------
   Component:    lib_p2p
   Invocation:   dune exec src/lib_p2p/test/test_p2p_maintenance.exe
   Subject:      Check maintenance mechanism.
*)

module Event = struct
  include Internal_event.Simple

  let section = ["test"; "p2p"; "maintenance"]

  let x_active_connections =
    declare_1
      ~section
      ~name:"x_active_connections"
      ~msg:"{connections_count} connections are actives."
      ~level:Info
      ("connections_count", Data_encoding.int31)

  let maintenance_start =
    declare_0
      ~section
      ~name:"maintenance_start"
      ~msg:"maintenance has started."
      ~level:Debug
      ()

  let maintenance_stop =
    declare_0
      ~section
      ~name:"maintenance_stop"
      ~msg:"maintenance finished."
      ~level:Debug
      ()

  let maintenance_debug =
    declare_1
      ~section
      ~name:"maintenance_debug"
      ~msg:"maintenance {debug}."
      ~level:Debug
      ("debug", Data_encoding.string)
end

let filteri f l =
  List.mapi (fun i x -> (i, x)) l
  |> List.filter (fun (i, x) -> f i x)
  |> List.split |> snd

let partitioni f l =
  let l1, l2 =
    List.partition (fun (i, x) -> f i x) (List.mapi (fun i x -> (i, x)) l)
  in
  let remove_i l = snd (List.split l) in
  (remove_i l1, remove_i l2)

(* Time after which each node of a test fails, which makes the whole test
   fail. Both tests normally take a few seconds, but they contain loops that
   wait or retry forever (see https://gitlab.com/tezos/tezos/-/issues/8295):
   without this timeout, a run that goes wrong hangs until the CI job times
   out, and the log does not say which test hung. *)
let node_timeout = 120.

let rec connect ~timeout connect_handler point =
  let open Lwt_syntax in
  let* () =
    Event.(emit maintenance_debug)
      (Format.asprintf "Connect to %a" P2p_point.Id.pp point)
  in
  let* r = P2p_connect_handler.connect connect_handler point ~timeout in
  match r with
  | Error (Tezos_p2p_services.P2p_errors.Connected :: _) -> (
      let pool = P2p_connect_handler.get_pool connect_handler in
      match P2p_pool.Connection.find_by_point pool point with
      | Some conn -> return_ok conn
      | None ->
          failwith
            "Something went wrong while connecting to %a"
            P2p_point.Id.pp
            point)
  | Error
      ((( Tezos_p2p_services.P2p_errors.Connection_failed
        | Tezos_p2p_services.P2p_errors.Pending_connection
        | Tezos_p2p_services.P2p_errors.Rejected_socket_connection
        | Tezos_p2p_services.P2p_errors.Rejected_by_nack _ | Canceled | Timeout
        | Tezos_p2p_services.P2p_errors.Rejected _ ) as head_err)
      :: _) ->
      let* () =
        Event.(emit maintenance_debug)
          (Format.asprintf
             "Connection to %a failed (%a) Retry@."
             P2p_point.Id.pp
             point
             (fun ppf err ->
               match err with
               | Tezos_p2p_services.P2p_errors.Connection_failed ->
                   Format.fprintf ppf "connection failed"
               | Tezos_p2p_services.P2p_errors.Pending_connection ->
                   Format.fprintf ppf "pending connection"
               | Tezos_p2p_services.P2p_errors.Rejected_socket_connection ->
                   Format.fprintf ppf "rejected"
               | Tezos_p2p_services.P2p_errors.Rejected_by_nack
                   {alternative_points = Some alternative_points; _} ->
                   Format.fprintf
                     ppf
                     "rejected (nack_v1, peer list: @[<h>%a@])"
                     P2p_point.Id.pp_list
                     alternative_points
               | Tezos_p2p_services.P2p_errors.Rejected_by_nack
                   {alternative_points = None; _} ->
                   Format.fprintf ppf "rejected (nack_v0)"
               | Canceled -> Format.fprintf ppf "canceled"
               | Timeout -> Format.fprintf ppf "timeout"
               | Tezos_p2p_services.P2p_errors.Rejected {peer; motive} ->
                   Format.fprintf
                     ppf
                     "rejected (%a) motive:%a"
                     P2p_peer.Id.pp
                     peer
                     P2p_rejection.pp
                     motive
               | _ -> assert false)
             head_err)
      in
      let* () = Lwt_unix.sleep (0.5 +. Random.float 2.) in
      connect ~timeout connect_handler point
  | (Ok _ | Error _) as res -> Lwt.return res

module Triggers = struct
  module Too_many_connections = struct
    (* Test.
       Test that a node with an active maintenance rejects connections once it
       has reached its connections threshold ([max_threshold] of its
       maintenance bounds), and that this does not trigger the maintenance.
       1 - [target] maintenance is configured to not be trigger by the timer.
       2 - [target] maintenance establishes connections to [client]s and finish
           its initial maintain.
       3 - [target] establishes more connections, one at a time, to reach
           exactly [max_threshold] active connections.
       4 - [client_overconnect] tries to establish a connection to [target],
           which must be rejected with [Too_many_connections].
       5 - Checks that [target] still has [max_threshold] active connections.

       The maintenance is only triggered when the number of active connections
       exceeds [max_threshold], which requires concurrent connections to be
       accepted at the same time: this test does not try to reproduce that. *)
    let target expected_connections max_connections overconnect_points
        (node : Node.t) =
      let open Lwt_result_syntax in
      (* As there is no way to deactivate the maintenance timer while keeping
         the maintenance active, we rely on the CI timeout being lesser than the
         maintenance_idle_time that we set.
      *)
      let maintenance_idle_time = Time.System.Span.of_seconds_exn 36000. in
      let time_between_looking_for_peers =
        Time.System.Span.of_seconds_exn 10.
      in
      let maintenance_watcher = Lwt_watcher.create_input () in
      let maintenance_log, maintenance_stopper =
        Lwt_watcher.create_stream maintenance_watcher
      in
      let* maintenance =
        let maintenance_config =
          {
            P2p_maintenance.maintenance_idle_time;
            private_mode = false;
            min_connections = 0;
            max_connections;
            expected_connections;
            time_between_looking_for_peers;
          }
        in
        P2p_maintenance.create
          maintenance_config
          node.connect_handler
          node.trigger
          ~log:(Lwt_watcher.notify maintenance_watcher)
      in
      (* Activate the maintenance and wait until it becomes idle. *)
      P2p_maintenance.activate maintenance ;
      let*! () = Event.(emit maintenance_start) () in
      let* () =
        P2p_test_utils.wait_pred_s
          ~pred:(fun log ->
            let*! e = Lwt_stream.get log in
            Lwt.return
            @@ Option.fold
                 ~none:false
                 ~some:(fun e -> e = P2p_connection.P2p_event.Maintenance_ended)
                 e)
          ~arg:maintenance_log
          ()
      in
      let pool = P2p_connect_handler.get_pool node.connect_handler in
      let*! () = Event.(emit maintenance_stop) () in
      let*! () =
        Event.(emit x_active_connections) (P2p_pool.active_connections pool)
      in
      let {P2p_connect_handler.max_threshold; _} =
        P2p_connect_handler.maintenance_bounds node.connect_handler
      in
      (* Connect to one point at a time, so that connections are never
         accepted concurrently, until [max_threshold] is reached. *)
      let rec fill points =
        let active_connections = P2p_pool.active_connections pool in
        if active_connections >= max_threshold then return_unit
        else
          match points with
          | [] ->
              failwith
                "Not enough points to reach %d active connections (%d active)"
                max_threshold
                active_connections
          | point :: points ->
              let* _conn =
                connect
                  ~timeout:(Time.System.Span.of_seconds_exn 10.)
                  node.connect_handler
                  point
              in
              fill points
      in
      let* () = fill overconnect_points in
      let*! () =
        Event.(emit x_active_connections) (P2p_pool.active_connections pool)
      in
      (* Let [client_overconnect] try to connect. *)
      let* () = Node.sync node in
      (* End of the test *)
      let* () = Node.sync node in
      let active_connections = P2p_pool.active_connections pool in
      let*! () = Event.(emit x_active_connections) active_connections in
      let* () =
        if active_connections <> max_threshold then
          failwith
            "Expected %d active connections, got %d"
            max_threshold
            active_connections
        else return_unit
      in
      Lwt_watcher.shutdown maintenance_stopper ;
      let*! () = P2p_maintenance.shutdown maintenance in
      return_unit

    let client (node : Node.t) =
      let open Lwt_result_syntax in
      (* Wait for [client_overconnect] *)
      let* () = Node.sync node in
      (* End of the test *)
      Node.sync node

    let client_overconnect (node : Node.t) =
      let open Lwt_result_syntax in
      (* Wait for [target] to reach [max_threshold] connections. *)
      let* () = Node.sync node in
      let* () =
        match node.points with
        | [] -> failwith "No point to connect to"
        | target_point :: _ -> (
            (* [target] is the first node, see [node] below. *)
            let*! res =
              P2p_connect_handler.connect
                node.connect_handler
                target_point
                ~timeout:(Time.System.Span.of_seconds_exn 10.)
            in
            match res with
            | Error
                (P2p_errors.Rejected_by_nack
                   {motive = P2p_rejection.Too_many_connections; _}
                :: _) ->
                return_unit
            | Ok _ ->
                failwith
                  "The connection to the target was accepted, it should have \
                   been rejected with Too_many_connections"
            | Error err ->
                failwith
                  "Unexpected error while connecting to the target: %a"
                  pp_print_trace
                  err)
      in
      (* End of the test *)
      Node.sync node

    let node expected_connections max_connections overconnect_points = function
      | 0 -> target expected_connections max_connections overconnect_points
      | 1 -> client_overconnect
      | _ -> client

    let prefix = function 0 -> "Target_" | 1 -> "Overco_" | _ -> "Client_"

    let trusted initial_points i points =
      if i = 0 then initial_points else points

    (* expected_connections = 24
     * List.length points = 42
     * max_connections = 36
     *)
    let run points_with_holding_fd =
      let expected_connections = 24 in
      let max_connections i =
        if i = 0 then 3 * expected_connections / 2
        else List.length points_with_holding_fd
      in
      (* min connection set to zero to avoid triggering the
         maintenance at node start *)
      let min_connections _ = 0 in
      let initial_points, overconnect_points =
        let client_points =
          filteri (fun i _ -> i > 1) points_with_holding_fd |> List.map fst
        in
        (* We create a list of points. some of them are going to be the initial
         * points, and other used to trigger too_many_connections. We discriminate
         * this using the index of the list *)
        partitioni (fun i _ -> i < expected_connections) client_points
      in
      Node.detach_nodes
        ~timeout:node_timeout
        ~prefix
        ~expected_connections:(fun _ -> expected_connections)
        ~max_connections
        ~min_connections
        (node expected_connections (max_connections 0) overconnect_points)
        points_with_holding_fd
        ~trusted:(trusted initial_points)
  end

  module Too_few_connections = struct
    (* Test.
       Test that the maintenance is triggered when there are too few active
       connections.
       1 - [target] maintenance is configured to not be trigger by the timer.
       2 - [target] maintenance establishes connections to [client]s and finish
           its initial maintain.
       3 - [target] closes its connections to reach [min_connections] active
           connections.
       5 - Checks that the connect handler triggers the maintenance and the
           maintenance starts. *)
    let target expected_connections min_connections (node : Node.t) =
      let open Lwt_result_syntax in
      (* As there is no way to deactivate the maintenance timer while keeping
         the maintenance active, we rely on the CI timeout being lesser than the
         maintenance_idle_time that we set.
      *)
      let maintenance_idle_time = Time.System.Span.of_seconds_exn 36000. in
      let time_between_looking_for_peers =
        Time.System.Span.of_seconds_exn 10.
      in
      let maintenance_watcher = Lwt_watcher.create_input () in
      let maintenance_log, maintenance_stopper =
        Lwt_watcher.create_stream maintenance_watcher
      in
      let* maintenance =
        let maintenance_config =
          {
            P2p_maintenance.maintenance_idle_time;
            private_mode = false;
            min_connections;
            max_connections = 400;
            expected_connections;
            time_between_looking_for_peers;
          }
        in
        P2p_maintenance.create
          maintenance_config
          node.connect_handler
          node.trigger
          ~log:(Lwt_watcher.notify maintenance_watcher)
      in
      (* Active the maintenance and wait until it become idle. *)
      P2p_maintenance.activate maintenance ;
      let* () =
        P2p_test_utils.wait_pred_s
          ~pred:(fun log ->
            let*! e = Lwt_stream.get log in
            Lwt.return
            @@ Option.fold
                 ~none:false
                 ~some:(fun e -> e = P2p_connection.P2p_event.Maintenance_ended)
                 e)
          ~arg:maintenance_log
          ()
      in
      let pool = P2p_connect_handler.get_pool node.connect_handler in
      let active_connections = P2p_pool.active_connections pool in
      let*! () = Event.(emit x_active_connections) active_connections in
      (* Close connections to reach min_connections. *)
      let nb_connections_to_close = active_connections - min_connections + 1 in
      let*! () =
        Lwt_list.iteri_p
          (fun i (_, conn) ->
            if i < nb_connections_to_close then
              P2p_conn.disconnect
                ~wait:true
                ~reason:(User "close connection to reach min_connections")
                conn
            else Lwt.return_unit)
          (P2p_pool.Connection.list pool)
      in
      let active_connections = P2p_pool.active_connections pool in
      let*! () = Event.(emit x_active_connections) active_connections in
      (* Check that the maintenance has been triggered. *)
      let* () =
        P2p_test_utils.wait_pred_s
          ~pred:(fun log ->
            let*! e = Lwt_stream.get log in
            Lwt.return
            @@ Option.fold
                 ~none:false
                 ~some:(fun e ->
                   e = P2p_connection.P2p_event.Too_few_connections)
                 e)
          ~arg:maintenance_log
          ()
      in
      let* () =
        P2p_test_utils.wait_pred_s
          ~pred:(fun log ->
            let*! e = Lwt_stream.get log in
            Lwt.return
            @@ Option.fold
                 ~none:false
                 ~some:(fun e ->
                   e = P2p_connection.P2p_event.Maintenance_started)
                 e)
          ~arg:maintenance_log
          ()
      in
      (* End of the test *)
      let* () = Node.sync node in
      Lwt_watcher.shutdown maintenance_stopper ;
      let*! () = P2p_maintenance.shutdown maintenance in
      return_unit

    let client (node : Node.t) =
      (* End of the test *)
      Node.sync node

    let node expected_connections min_connections i =
      if i = 0 then target expected_connections min_connections else client

    let prefix i = if i = 0 then "Target_" else "Client_"

    (*let trusted initial_points i points =*)
    (*if i = 0 then initial_points else points*)

    let run points =
      let expected_connections = 36 in
      let min_connections i = if i = 0 then expected_connections / 2 else 0 in
      Node.detach_nodes
        ~timeout:node_timeout
        ~prefix
        ~expected_connections:(fun _ -> expected_connections)
        ~min_connections
        (node expected_connections (min_connections 0))
        points
  end

  module Timed = struct
    (* TODO: https://gitlab.com/tezos/tezos/-/issues/7357
       Checks that the maintenance maintains every
       [P2p_maintenance.config.maintenance_idle_time] seconds. *)
    let _run _nodes = Lwt_result_syntax.return_unit
  end
end

let wrap addr n f =
  Alcotest_lwt.test_case n `Quick (fun _ () ->
      let open Lwt_syntax in
      let rec aux n f =
        let points = Node.gen_points 42 addr in
        let* r = f points in
        match r with
        | Ok () -> Lwt.return_unit
        | Error (Exn (Unix.Unix_error ((EADDRINUSE | EADDRNOTAVAIL), _, _)) :: _)
          ->
            aux n f
        | Error error ->
            Format.kasprintf Stdlib.failwith "%a" pp_print_trace error
      in
      aux n f)

let main () =
  let rules =
    match Tezt.Cli.Logs.level with
    | Quiet | Error | Warn | Report | Info -> None
    | Debug ->
        Some
          "test.p2p.maintenance -> debug; p2p.maintenance -> debug; \
           p2p.connect_handler -> debug; test.p2p.node -> debug"
  in
  let log_cfg = Tezos_base_unix.Logs_simple_config.create_cfg ?rules () in
  let config =
    Tezos_base_unix.Internal_event_unix.make_with_defaults ~log_cfg ()
  in
  let () =
    Tezos_base_unix.Internal_event_unix.init ~config () |> Lwt_main.run
  in
  let addr = Node.default_ipv6_addr in
  Lwt_main.run
  @@ Alcotest_lwt.run
       ~__FILE__
       "tezos-p2p"
       [
         ( "p2p-maintenance",
           [
             wrap addr "triggers.too-few-connections" (fun points ->
                 Triggers.Too_few_connections.run points);
             wrap addr "too-many-connections.rejected" (fun points ->
                 Triggers.Too_many_connections.run points);
           ] );
       ]

let () =
  Sys.catch_break true ;
  try main () with _ -> ()

let () = Tezt.Test.run ()
