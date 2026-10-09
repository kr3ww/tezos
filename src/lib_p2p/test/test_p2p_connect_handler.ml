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

(** Testing
    -------
    Component:    P2P
    Invocation:   dune exec src/lib_p2p/test/test_p2p_connect_handler.exe
    Subject:      Test that P2p_connect_handler is well-behaved
*)

let tztest = Tezos_base_test_helpers.Tztest.tztest

let dependencies :
    (unit, unit, unit) P2p_connect_handler.Internal_for_tests.dependencies =
  P2p_connect_handler.Internal_for_tests.mock_dependencies ()

let point_id : P2p_point.Id.t = (P2p_addr.of_string_exn "0.0.0.0", 0)

let test_connect_destroy =
  let open Lwt_result_syntax in
  tztest "Connect then destroy" `Quick @@ fun () ->
  let* t =
    P2p_connect_handler.Internal_for_tests.create
      (`Make_default_pool ())
      (`Dependencies dependencies)
  in
  let* _conn = P2p_connect_handler.connect t point_id in
  let*! () = P2p_connect_handler.destroy t in
  return_unit

(** Check that we don't remove the accepted connection too early (before the authentication succeeds or fails),
   otherwise there is a risk of too many open file descriptors.

   The trick is to have an inner function (like [socket_accept]) hang to avoid a race condition in the test
   between [accept] and the assertion. *)
let test_correct_incoming_connection_number =
  let open Lwt_result_syntax in
  tztest "Don't remove incoming connections too early" `Quick @@ fun () ->
  let config =
    {
      P2p_connect_handler.Internal_for_tests.dumb_config with
      authentication_timeout =
        Ptime.Span.of_int_s 5 (* Don't wait too long when the test fails *);
    }
  in
  let socket_accept_hanging_forever ?incoming_message_queue_size:_
      ?outgoing_message_queue_size:_ ?binary_chunks_size:_ ~canceler:_ _ _ =
    let rec loop () =
      let*! () = Lwt_unix.sleep 1. in
      loop ()
    in
    loop ()
  in
  let dependencies =
    {dependencies with socket_accept = socket_accept_hanging_forever}
  in
  let incoming = P2p_point.Table.create 0 in
  let* t =
    P2p_connect_handler.Internal_for_tests.create
      ~config
      ~incoming
      (`Make_default_pool ())
      (`Dependencies dependencies)
  in
  let* fd = P2p_fd.socket () in
  Alcotest.(
    check'
      int
      ~msg:"Before accepting, no incoming connection"
      ~expected:0
      ~actual:(P2p_point.Table.length incoming)) ;
  P2p_connect_handler.accept t fd point_id ;
  Alcotest.(
    check'
      int
      ~msg:"After first accept, 1 incoming connection"
      ~expected:1
      ~actual:(P2p_point.Table.length incoming)) ;
  return_unit

let test_on_new_connection =
  let open Lwt_result_syntax in
  let check ~msg ~expected ~actual =
    Alcotest.(check' int ~msg ~expected ~actual)
  in
  tztest "on_new_connection hook is triggered on new connection" `Quick
  @@ fun () ->
  let* t =
    P2p_connect_handler.Internal_for_tests.create
      (`Make_default_pool ())
      (`Dependencies dependencies)
  in
  let num_connect = ref 0 in
  let num_disconnect = ref 0 in
  P2p_connect_handler.on_new_connection t (fun _id _conn -> incr num_connect) ;
  P2p_connect_handler.on_disconnection t (fun _id -> incr num_disconnect) ;
  check
    ~msg:"Before any connection, on_new_connection is never called"
    ~expected:0
    ~actual:!num_connect ;
  check
    ~msg:"Before any connection, on_disconnection is never called"
    ~expected:0
    ~actual:!num_disconnect ;
  let* conn = P2p_connect_handler.connect t point_id in
  check
    ~msg:"After connect, on_new_connection called"
    ~expected:1
    ~actual:!num_connect ;
  check
    ~msg:"After connect, on_disconnection is not called"
    ~expected:0
    ~actual:!num_disconnect ;
  let*! () =
    P2p_conn.disconnect ~wait:true ~reason:(User "explicit disconnect") conn
  in
  check
    ~msg:"After disconnect, on_new_connection is not called"
    ~expected:1
    ~actual:!num_connect ;
  check
    ~msg:"After disconnect, on_disconnection is called"
    ~expected:1
    ~actual:!num_disconnect ;
  let*! () = P2p_connect_handler.destroy t in
  check
    ~msg:"After destruction, no new call to on_new_connection"
    ~expected:1
    ~actual:!num_connect ;
  check
    ~msg:"After destruction, no new call to on_disconnection"
    ~expected:1
    ~actual:!num_disconnect ;
  return_unit

let test_expected_hybrid_identity =
  let open Lwt_result_syntax in
  tztest "Hybrid pins reject legacy fallback and substituted keys" `Quick
  @@ fun () ->
  let identity = P2p_identity.generate_with_pow_target_0 () in
  let legacy_peer_id = identity.peer_id in
  let hybrid_peer_id = P2p_identity.authenticated_peer_id identity in
  let info = P2p_connection.Internal_for_tests.Info.mock () in
  let check ?legacy_peer_id expected_peer_id received_peer_id =
    let point =
      P2p_point_state.Info.create
        ~expected_peer_id
        (fst point_id)
        (snd point_id)
    in
    P2p_connect_handler.Internal_for_tests.check_expected_peer_id
      ?legacy_peer_id
      (Some point)
      {info with peer_id = received_peer_id}
  in
  let rejected result =
    match result with
    | Error (P2p_errors.Identity_check_failure _ :: _) -> ()
    | Error trace -> Alcotest.failf "Unexpected error: %a" pp_print_trace trace
    | Ok () -> Alcotest.fail "Incorrect identity accepted"
  in
  let* () = check hybrid_peer_id hybrid_peer_id in
  let* () = check ~legacy_peer_id legacy_peer_id hybrid_peer_id in
  let*! strict = check legacy_peer_id hybrid_peer_id in
  rejected strict ;
  let*! downgraded = check ~legacy_peer_id hybrid_peer_id legacy_peer_id in
  rejected downgraded ;
  let substitute = P2p_identity.generate_with_pow_target_0 () in
  let substitute = {identity with authentication = substitute.authentication} in
  let*! substituted =
    check
      ~legacy_peer_id
      hybrid_peer_id
      (P2p_identity.authenticated_peer_id substitute)
  in
  rejected substituted ;
  return_unit

let test_live_legacy_alias =
  let open Lwt_result_syntax in
  tztest "Legacy pins, trust and bans apply to a live hybrid connection" `Quick
  @@ fun () ->
  let legacy_peer_id = (P2p_identity.generate_with_pow_target_0 ()).peer_id in
  let dependencies =
    {
      dependencies with
      peer_state_info_trusted = P2p_peer_state.Info.trusted;
      point_state_info_trusted = P2p_point_state.Info.trusted;
      socket_authenticate =
        (fun ~canceler:_
             ~proof_of_work_target:_
             ~incoming:_
             _
             ?allow_legacy_crypto:_
             _
             ?advertised_port:_
             _
             _
             _
           ->
          let* auth =
            P2p_socket.Internal_for_tests.mock_authenticated_connection
              ~legacy_peer_id
              ()
          in
          return (P2p_connection.Internal_for_tests.Info.mock (), auth));
    }
  in
  let config =
    {
      P2p_connect_handler.Internal_for_tests.dumb_config with
      private_mode = false;
    }
  in
  let* handler =
    P2p_connect_handler.Internal_for_tests.create
      ~config
      (`Make_default_pool ())
      (`Dependencies dependencies)
  in
  let pool = P2p_connect_handler.get_pool handler in
  P2p_pool.Peers.trust pool legacy_peer_id ;
  let* conn =
    P2p_connect_handler.connect
      ~expected_peer_id:legacy_peer_id
      handler
      point_id
  in
  Alcotest.(
    check
      bool
      "Preserve trusted connection status"
      true
      (P2p_conn.trusted_node conn)) ;
  let*! () = P2p_pool.set_expected_peer_id pool point_id legacy_peer_id in
  Alcotest.(
    check
      int
      "Valid legacy pin keeps connection"
      1
      (P2p_pool.active_connections pool)) ;
  let*! () = P2p_pool.Peers.ban pool legacy_peer_id in
  Alcotest.(
    check
      int
      "Legacy ban disconnects hybrid peer"
      0
      (P2p_pool.active_connections pool)) ;
  let*! () = P2p_connect_handler.destroy handler in
  return_unit

let tests =
  [
    test_connect_destroy;
    test_correct_incoming_connection_number;
    test_on_new_connection;
    test_expected_hybrid_identity;
    test_live_legacy_alias;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ "tezos-p2p" [("p2p.connect_handler", tests)]
  |> Lwt_main.run

let () = Tezt.Test.run ()
