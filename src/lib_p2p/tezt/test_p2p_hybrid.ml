(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Arthur Breitman                               *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    P2P
    Invocation:   dune exec src/lib_p2p/tezt/main.exe -- --file test_p2p_hybrid.ml
    Subject:      Hybrid negotiation, legacy compatibility, and rejection.
*)

module Wire = P2p_socket.Internal_for_tests
module Kem = Tezos_crypto.X25519_mlkem768

let version p2p_version = {P2p_test_utils.version with p2p_version}

let pow = Tezos_crypto.Crypto_box.make_pow_target 0.

let address = Ipaddr.V6.of_string_exn "::ffff:127.0.0.1"

(* Both peers run in the same process, so these tests do not depend on the
   fork-based socket tests which are disabled in CI. *)
let with_connections test =
  let open Lwt_result_syntax in
  let* sched = P2p_io_scheduler.create ~read_buffer_size:4096 () in
  let* listener, port = P2p_test_utils.listen address in
  let canceler = Lwt_canceler.create () in
  Lwt.finalize
    (fun () ->
      let run () =
        let*! outgoing, incoming =
          Lwt.both
            (P2p_test_utils.raw_connect sched address port)
            (P2p_test_utils.raw_accept sched listener)
        in
        let*? outgoing =
          match outgoing with
          | Ok fd -> Ok fd
          | Error (Either.Right trace) -> Error trace
          | Error (Either.Left _) -> Error [P2p_errors.Connection_failed]
        in
        let*? incoming, _ = incoming in
        let*! initiator_id = P2p_identity.generate pow in
        let*! responder_id = P2p_identity.generate pow in
        test ~canceler outgoing incoming initiator_id responder_id
      in
      Lwt.pick
        [
          run ();
          (let*! () = Lwt_unix.sleep 10. in
           Test.fail "P2P hybrid test timed out");
        ])
    (fun () ->
      let*! () = Error_monad.cancel_with_exceptions canceler in
      let*! () = Lwt_unix.close listener in
      P2p_io_scheduler.shutdown sched)

let authenticate ?(allow_legacy_crypto = true) ~canceler ~incoming fd identity
    p2p_version =
  P2p_socket.authenticate
    ~canceler
    ~proof_of_work_target:pow
    ~incoming
    fd
    ~allow_legacy_crypto
    (address, 9732)
    identity
    (version p2p_version)
    P2p_test_utils.conn_meta_config

let register title test =
  Test.register
    ~__FILE__
    ~title:("p2p hybrid: " ^ title)
    ~tags:["p2p"; "socket"; "mlkem"]
    (fun () ->
      let open Lwt_syntax in
      let* result = with_connections test in
      match result with
      | Ok () -> Lwt.return_unit
      | Error trace -> Test.fail "%a" pp_print_trace trace)

let test_versions ?(allow_legacy_crypto = true) client_version server_version =
  register
    (Format.asprintf
       "traffic with versions %a/%a (legacy allowed: %b)"
       P2p_version.pp
       client_version
       P2p_version.pp
       server_version
       allow_legacy_crypto)
    (fun ~canceler outgoing incoming client_id server_id ->
      let open Lwt_result_syntax in
      let peer ~incoming fd identity expected_id version text expected =
        let* info, auth =
          authenticate
            ~allow_legacy_crypto
            ~canceler
            ~incoming
            fd
            identity
            version
        in
        let id identity =
          if
            client_version >= P2p_version.two
            && server_version >= P2p_version.two
          then P2p_identity.authenticated_peer_id identity
          else identity.P2p_identity.peer_id
        in
        Check.is_true
          (P2p_peer.Id.equal info.peer_id (id expected_id))
          ~error_msg:"Peer identity changed" ;
        let* conn = P2p_socket.accept ~canceler auth Data_encoding.string in
        Check.is_true
          (P2p_peer.Id.equal (P2p_socket.local_peer_id conn) (id identity))
          ~error_msg:"Local identity disagrees with remote locator seed" ;
        let* () = P2p_socket.write_sync conn text in
        let* _, received = P2p_socket.read conn in
        Check.(received = expected)
          Check.string
          ~error_msg:"Received %L instead of %R" ;
        return conn
      in
      let*! client, server =
        Lwt.both
          (peer
             ~incoming:false
             outgoing
             client_id
             server_id
             client_version
             "client"
             "server")
          (peer
             ~incoming:true
             incoming
             server_id
             client_id
             server_version
             "server"
             "client")
      in
      let*? client = client in
      let*? server = server in
      let*! () = P2p_socket.close ~reason:(User "test complete") client in
      let*! () = P2p_socket.close ~reason:(User "test complete") server in
      return_unit)

let raw_greeting_data ~canceler ?(incoming = false)
    ?(change_transcript = Fun.id) fd identity p2p_version =
  let open Lwt_result_syntax in
  let greeting =
    Wire.Connection_message.create identity None (version p2p_version)
  in
  let* sent_msg = Wire.Connection_message.write ~canceler fd greeting in
  let* remote, recv_msg =
    Wire.Connection_message.read ~canceler (P2p_io_scheduler.to_readable fd)
  in
  return
    ( Wire.Crypto.create_data
        ~incoming
        ~sent_msg:(change_transcript (Bytes.copy sent_msg))
        ~recv_msg
        ~sk:identity.P2p_identity.secret_key
        ~pk:(Wire.Connection_message.get_public_key remote),
      sent_msg,
      recv_msg )

let raw_greeting ~canceler ?incoming ?change_transcript fd identity p2p_version
    =
  let open Lwt_result_syntax in
  let+ crypto, _, _ =
    raw_greeting_data
      ~canceler
      ?incoming
      ?change_transcript
      fd
      identity
      p2p_version
  in
  crypto

let raw_hybrid ~canceler ~incoming fd identity =
  let open Lwt_result_syntax in
  let* crypto, sent_msg, recv_msg =
    raw_greeting_data ~canceler ~incoming fd identity P2p_version.two
  in
  Wire.Hybrid.upgrade ~canceler ~incoming ~sent_msg ~recv_msg fd crypto

let test_rejection title ?(client_version = P2p_version.two) ?change_transcript
    send expected_error =
  register title (fun ~canceler outgoing incoming client_id server_id ->
      let open Lwt_result_syntax in
      let server =
        authenticate ~canceler ~incoming:true incoming server_id P2p_version.two
      in
      let client =
        let* crypto =
          raw_greeting
            ~canceler
            ?change_transcript
            outgoing
            client_id
            client_version
        in
        send ~canceler outgoing crypto
      in
      let*! server, client = Lwt.both server client in
      let*? () = client in
      (match server with
      | Error trace when List.exists expected_error trace -> ()
      | Error trace -> Test.fail "Unexpected rejection: %a" pp_print_trace trace
      | Ok _ -> Test.fail "Invalid handshake was accepted") ;
      return_unit)

let invalid_share mutate ~canceler fd crypto =
  let open Lwt_result_syntax in
  let*? state, share =
    Result.map_error (fun _ -> [P2p_errors.Invalid_auth]) (Kem.initiate ())
  in
  Kem.destroy state ;
  mutate share ;
  Wire.Crypto.write_chunk ~canceler fd crypto share

let test_initiator_rejection title send expected_error =
  register title (fun ~canceler outgoing incoming client_id server_id ->
      let open Lwt_result_syntax in
      let client =
        authenticate
          ~canceler
          ~incoming:false
          outgoing
          client_id
          P2p_version.two
      in
      let server =
        let* crypto =
          raw_greeting
            ~canceler
            ~incoming:true
            incoming
            server_id
            P2p_version.two
        in
        let* _share =
          Wire.Crypto.read_chunk
            ~canceler
            ~expected_size:Kem.initiator_share_size
            (P2p_io_scheduler.to_readable incoming)
            crypto
        in
        send ~canceler incoming crypto
      in
      let*! client, server = Lwt.both client server in
      let*? () = server in
      (match client with
      | Error trace when List.exists expected_error trace -> ()
      | Error trace ->
          Test.fail "Unexpected initiator error: %a" pp_print_trace trace
      | Ok _ -> Test.fail "Invalid responder was accepted") ;
      return_unit)

let expect_rejection result expected_error =
  match result with
  | Error trace when List.exists expected_error trace -> ()
  | Error trace -> Test.fail "Unexpected rejection: %a" pp_print_trace trace
  | Ok _ -> Test.fail "Invalid handshake was accepted"

let test_strict_policy incoming legacy_version =
  register
    (Format.asprintf
       "strict policy rejects version %a (incoming: %b)"
       P2p_version.pp
       legacy_version
       incoming)
    (fun ~canceler outgoing accepted client_id server_id ->
      let open Lwt_result_syntax in
      let local, remote, identity, remote_identity =
        if incoming then (accepted, outgoing, server_id, client_id)
        else (outgoing, accepted, client_id, server_id)
      in
      let*! result, greeting =
        Lwt.both
          (authenticate
             ~allow_legacy_crypto:false
             ~canceler
             ~incoming
             local
             identity
             P2p_version.two)
          (raw_greeting
             ~canceler
             ~incoming:(not incoming)
             remote
             remote_identity
             legacy_version)
      in
      let*? _ = greeting in
      expect_rejection result (function
        | P2p_rejection.Rejecting {motive = Deprecated_p2p_version} -> true
        | _ -> false) ;
      return_unit)

module Signature = P2p_identity.Authentication.Signature

let auth_encoding =
  Data_encoding.(
    tup2 Signature.Public_key.encoding Tezos_crypto.Crypto_box.nonce_encoding)

let auth_payload (identity : P2p_identity.t) =
  match identity.authentication with
  | None -> Test.fail "Missing test authentication key"
  | Some auth ->
      ( auth,
        Data_encoding.Binary.to_bytes_exn
          auth_encoding
          (auth.public_key, auth.proof_of_work_stamp) )

let test_auth_rejection title ~incoming send expected_error =
  register
    (Format.asprintf "%s (incoming: %b)" title incoming)
    (fun ~canceler outgoing accepted client_id server_id ->
      let open Lwt_result_syntax in
      let local, remote, identity, remote_identity =
        if incoming then (accepted, outgoing, server_id, client_id)
        else (outgoing, accepted, client_id, server_id)
      in
      let honest =
        authenticate ~canceler ~incoming local identity P2p_version.two
      in
      let attacker =
        let* crypto, transcript =
          raw_hybrid ~canceler ~incoming:(not incoming) remote remote_identity
        in
        send
          ~canceler
          ~incoming:(not incoming)
          remote
          crypto
          transcript
          remote_identity
          identity
      in
      let*! honest, attacker = Lwt.both honest attacker in
      let*? () = attacker in
      expect_rejection honest expected_error ;
      return_unit)

let exchange_auth ~canceler fd crypto payload =
  let open Lwt_result_syntax in
  let* () = Wire.Crypto.write_chunk ~canceler fd crypto (Bytes.copy payload) in
  Wire.Crypto.read_chunk ~canceler (P2p_io_scheduler.to_readable fd) crypto

let bad_signature kind ~canceler ~incoming fd crypto transcript identity victim
    =
  let open Lwt_result_syntax in
  let auth, payload = auth_payload identity in
  let payload =
    if kind = `Substitution then snd (auth_payload victim) else payload
  in
  let* remote = exchange_auth ~canceler fd crypto payload in
  let initiator, responder =
    if incoming then (remote, payload) else (payload, remote)
  in
  let transcript =
    if kind = `Replay then Bytes.make 32 '\000' else transcript
  in
  let signed = Bytes.concat Bytes.empty [transcript; initiator; responder] in
  let responder_role = if kind = `Reflection then not incoming else incoming in
  let watermark =
    Bytes.of_string
      (if responder_role then "octez-p2p-auth-v2/responder"
       else "octez-p2p-auth-v2/initiator")
  in
  let signature =
    Signature.sign ~watermark auth.secret_key signed |> Signature.to_bytes
  in
  if kind = `Forgery then Bytes.fill signature 0 (Bytes.length signature) '\000' ;
  Wire.Crypto.write_chunk ~canceler fd crypto signature

let () =
  List.iter
    (fun (client, server) -> test_versions client server)
    P2p_version.[(two, two); (two, one); (one, two); (two, zero); (zero, two)] ;
  test_versions ~allow_legacy_crypto:false P2p_version.two P2p_version.two ;
  List.iter
    (fun incoming ->
      List.iter (test_strict_policy incoming) P2p_version.[zero; one] ;
      List.iter
        (fun (title, kind) ->
          test_auth_rejection title ~incoming (bad_signature kind) (function
            | P2p_errors.Invalid_auth -> true
            | _ -> false))
        [
          ("reject forged signature with classical keys known", `Forgery);
          ("reject signature from opposite role", `Reflection);
          ("reject signature from another transcript", `Replay);
          ("reject substituted authentication public key", `Substitution);
        ] ;
      test_auth_rejection
        "reject oversized authentication key"
        ~incoming
        (fun ~canceler ~incoming:_ fd _ _ _ _ ->
          P2p_io_scheduler.write ~canceler fd (Bytes.make 2 '\255'))
        (function
          | P2p_errors.Invalid_incoming_ciphertext_size -> true | _ -> false) ;
      test_auth_rejection
        "reject oversized authentication signature"
        ~incoming
        (fun ~canceler ~incoming:_ fd crypto _ identity _ ->
          let open Lwt_result_syntax in
          let* _ =
            exchange_auth ~canceler fd crypto (snd (auth_payload identity))
          in
          P2p_io_scheduler.write ~canceler fd (Bytes.make 2 '\255'))
        (function
          | P2p_errors.Invalid_incoming_ciphertext_size -> true | _ -> false) ;
      test_auth_rejection
        "cancel while waiting for authentication signature"
        ~incoming
        (fun ~canceler ~incoming:_ fd crypto _ identity _ ->
          let open Lwt_result_syntax in
          let* _ =
            exchange_auth ~canceler fd crypto (snd (auth_payload identity))
          in
          let*! () = Error_monad.cancel_with_exceptions canceler in
          return_unit)
        (function
          | Error_monad.Canceled | P2p_errors.Connection_closed -> true
          | _ -> false))
    [false; true] ;
  test_initiator_rejection
    "initiator rejects low-order responder key"
    (fun ~canceler fd crypto ->
      Wire.Crypto.write_chunk
        ~canceler
        fd
        crypto
        (Bytes.make Kem.responder_share_size '\000'))
    (function P2p_errors.Invalid_auth -> true | _ -> false) ;
  test_initiator_rejection
    "initiator rejects oversized reply without waiting for payload"
    (fun ~canceler fd _ ->
      P2p_io_scheduler.write ~canceler fd (Bytes.make 2 '\255'))
    (function
      | P2p_errors.Invalid_incoming_ciphertext_size -> true | _ -> false) ;
  test_initiator_rejection
    "cancel while waiting for hybrid reply"
    (fun ~canceler _ _ ->
      let open Lwt_syntax in
      let* () = Error_monad.cancel_with_exceptions canceler in
      Lwt.return_ok ())
    (* Cancellation can surface through the scheduler closing the reader. *)
    (function
      | Error_monad.Canceled | P2p_errors.Connection_closed -> true | _ -> false) ;
  test_rejection
    "reject non-canonical encapsulation key"
    (invalid_share (fun share -> Bytes.fill share 0 3 '\255'))
    (function P2p_errors.Invalid_auth -> true | _ -> false) ;
  test_rejection
    "reject low-order ephemeral X25519 key"
    (invalid_share (fun share -> Bytes.fill share 1184 32 '\000'))
    (function P2p_errors.Invalid_auth -> true | _ -> false) ;
  test_rejection
    "reject oversized hybrid header without waiting for payload"
    (fun ~canceler fd _ ->
      let header = Bytes.make 2 '\255' in
      P2p_io_scheduler.write ~canceler fd header)
    (function
      | P2p_errors.Invalid_incoming_ciphertext_size -> true | _ -> false) ;
  test_rejection
    "reject encrypted share with invalid tag"
    (fun ~canceler fd _ ->
      let length =
        Kem.initiator_share_size + Tezos_crypto.Crypto_box.tag_length
      in
      let frame = Bytes.make (length + 2) '\000' in
      TzEndian.set_uint16 frame 0 length ;
      P2p_io_scheduler.write ~canceler fd frame)
    (function P2p_errors.Decipher_error -> true | _ -> false) ;
  test_rejection
    "reject version stripping"
    ~client_version:P2p_version.one
    ~change_transcript:(fun hello ->
      (* The sender advertised v2; a network attacker changed the last uint16
         of its greeting to v1. The authenticated transcript must disagree. *)
      TzEndian.set_uint16 hello (Bytes.length hello - 2) 2 ;
      hello)
    (fun ~canceler fd crypto ->
      Wire.Crypto.write_chunk ~canceler fd crypto Bytes.empty)
    (function P2p_errors.Decipher_error -> true | _ -> false)
