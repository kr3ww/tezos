(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Arthur Breitman                              *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Crypto
    Invocation:   dune exec src/lib_crypto/test/main.exe -- --file test_x25519_mlkem768.ml
    Subject:      Hybrid key agreement, validation, and transcript binding.
*)

module Kem = X25519_mlkem768

let get = function Ok value -> value | Error reason -> Test.fail "%s" reason

let reject result =
  Check.is_true (Result.is_error result) ~error_msg:"Invalid input accepted"

let transcript client server =
  [
    Bytes.of_string "initiator hello";
    Bytes.of_string "responder hello";
    client;
    server;
  ]

let message = Bytes.of_string "hybrid P2P traffic"

let encrypt key = Crypto_box.fast_box key Crypto_box.zero_nonce message

let decrypts key ciphertext =
  match Crypto_box.fast_box_open key Crypto_box.zero_nonce ciphertext with
  | Some plaintext -> Bytes.equal plaintext message
  | None -> false

let exchange ?(change_reply = Fun.id) ?(change_transcript = Fun.id) () =
  let state, client = get (Kem.initiate ()) in
  Fun.protect
    ~finally:(fun () -> Kem.destroy state)
    (fun () ->
      let server, server_secret = get (Kem.respond client) in
      let transcript = transcript client server in
      let server_key = get (Kem.derive_channel_key server_secret ~transcript) in
      let client_secret = get (Kem.complete state (change_reply server)) in
      let client_key =
        get
          (Kem.derive_channel_key
             client_secret
             ~transcript:(change_transcript transcript))
      in
      (client_key, server_key))

let register title test =
  Test.register
    ~__FILE__
    ~title:("X25519MLKEM768: " ^ title)
    ~tags:["crypto"; "mlkem"; "p2p"]
    (fun () ->
      test () ;
      Lwt.return_unit)

let () =
  register "bidirectional traffic and fresh keys" (fun () ->
      let client, server = exchange () in
      Check.is_true
        (decrypts server (encrypt client) && decrypts client (encrypt server))
        ~error_msg:"The peers derived different channel keys" ;
      let other, _ = exchange () in
      Check.is_false
        (decrypts other (encrypt client))
        ~error_msg:"Independent connections reused a traffic key") ;
  register "bind the negotiation transcript" (fun () ->
      let client, server =
        exchange
          ~change_transcript:(fun t -> Bytes.of_string "tampered" :: t)
          ()
      in
      Check.is_false
        (decrypts server (encrypt client))
        ~error_msg:"A modified transcript produced the same key") ;
  register "ML-KEM implicit rejection fails key confirmation" (fun () ->
      let client, server =
        exchange
          ~change_reply:(fun share ->
            let share = Bytes.copy share in
            Bytes.set share 0 (Char.chr (Char.code (Bytes.get share 0) lxor 1)) ;
            share)
          ()
      in
      Check.is_false
        (decrypts server (encrypt client))
        ~error_msg:"A modified ML-KEM ciphertext passed key confirmation") ;
  register "reject malformed shares and low-order X25519 points" (fun () ->
      List.iter
        (fun size -> reject (Kem.respond (Bytes.make size '\000')))
        [0; 32; 1184; 1215; 1217] ;
      List.iter
        (fun size ->
          let state, _ = get (Kem.initiate ()) in
          reject (Kem.complete state (Bytes.make size '\000')) ;
          Kem.destroy state)
        [0; 32; 1088; 1119; 1121] ;
      List.iter
        (fun low_order ->
          let state, client = get (Kem.initiate ()) in
          let server, server_secret = get (Kem.respond client) in
          ignore (get (Kem.derive_channel_key server_secret ~transcript:[])) ;
          Bytes.fill client 1184 32 '\000' ;
          Bytes.set client 1184 low_order ;
          reject (Kem.respond client) ;
          Bytes.fill server 1088 32 '\000' ;
          Bytes.set server 1088 low_order ;
          reject (Kem.complete state server))
        ['\000'; '\001']) ;
  register "reject non-canonical ML-KEM public keys" (fun () ->
      let state, client = get (Kem.initiate ()) in
      Fun.protect
        ~finally:(fun () -> Kem.destroy state)
        (fun () ->
          (* Two 12-bit coefficients of 4095, outside the field of size 3329. *)
          Bytes.fill client 0 3 '\255' ;
          reject (Kem.respond client))) ;
  register "consume and erase ephemeral state" (fun () ->
      let state, client = get (Kem.initiate ()) in
      let server, secret = get (Kem.respond client) in
      ignore (get (Kem.derive_channel_key secret ~transcript:[])) ;
      let secret = get (Kem.complete state server) in
      ignore (get (Kem.derive_channel_key secret ~transcript:[])) ;
      reject (Kem.complete state server) ;
      Kem.destroy state ;
      let state, _ = get (Kem.initiate ()) in
      Kem.destroy state ;
      Kem.destroy state ;
      reject (Kem.complete state server))
