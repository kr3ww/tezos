(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Arthur Breitman                               *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Crypto
    Invocation:   dune exec src/lib_crypto/test/main.exe -- --file test_x25519_mlkem768.ml
    Subject:      Hybrid key agreement, validation, and transcript binding.
*)

module Kem = X25519_mlkem768
module Bindings = Octez_libcrux_ml_dsa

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
      reject (Kem.complete state server)) ;
  register "validate FFI input lengths" (fun () ->
      List.iter
        (fun size ->
          reject
            (Bindings.octez_libcrux_ml_kem_768_generate
               (Bytes.make size '\000')))
        [0; 63; 65] ;
      let sk, pk =
        get (Bindings.octez_libcrux_ml_kem_768_generate (Bytes.make 64 '\042'))
      in
      Fun.protect
        ~finally:(fun () -> Bindings.octez_libcrux_ml_kem_768_destroy sk)
        (fun () ->
          List.iter
            (fun size ->
              reject
                (Bindings.octez_libcrux_ml_kem_768_encapsulate
                   pk
                   (Bytes.make size '\000')))
            [0; 31; 33] ;
          List.iter
            (fun size ->
              reject
                (Bindings.octez_libcrux_ml_kem_768_encapsulate
                   (Bytes.make size '\000')
                   (Bytes.make 32 '\042')))
            [0; 1183; 1185] ;
          reject (Bindings.octez_libcrux_ml_kem_768_decapsulate sk Bytes.empty)))

(* NIST ACVP-Server, FIPS 203 internal projections, group 2 / case 26:
   https://github.com/usnistgov/ACVP-Server/tree/master/gen-val/json-files/
   ML-KEM-keyGen-FIPS203 and ML-KEM-encapDecap-FIPS203.
   SHA-256 digests compact the expected public key and ciphertext; the
   encapsulation key is the independent input from NIST's second vector. *)
let hex s =
  match Hex.to_bytes (`Hex s) with
  | Some bytes -> bytes
  | None -> Test.fail "Invalid hexadecimal test vector"

let digest bytes =
  Hacl_star.Hacl.SHA2_256.hash bytes |> Hex.of_bytes |> Hex.show

let () =
  register "NIST ACVP key generation and encapsulation" (fun () ->
      let seed =
        hex
          "e582b7d75e6c80b05ae392a1fc9f7153b12390fd99930368cc67a768baebc8a01cdacb8740c0b87c4a379575f187b367cbfa3b300bf591b109f79816e9cbe8f0"
      in
      let sk, pk = get (Bindings.octez_libcrux_ml_kem_768_generate seed) in
      Bindings.octez_libcrux_ml_kem_768_destroy sk ;
      Check.(
        digest pk
        = "4158f6afb5e516c99f1da07da8c651348422b17c1f4e9a08ad73fb1f91249b3e")
        Check.string
        ~error_msg:"NIST key generation mismatch: %L <> %R" ;
      let pk =
        hex
          "9c6839354086919bc7b8a547ff18b523075fd1706856400952489e4cd13ed8b17a817a3076e0947b860ec9558bd9d3c94df5418a7a7301763999c09996715ce32aacfef767a44969925949cc9b8120cb78953bcf6fb8282427cb3f4cbbc50ab23274493a8ba7e5c09088160fda731b55980867912bac53125b27073bb502afac5e74973e0f3601dc50ce08cc7f3fa44ce331a43f9673be745295e693077264a8e238f0a912c0a59c44d561e2a8bd831541fe869b3110b051100db3517f87510ecad8651ce4998bb648002ba41a5351fa2a4ed94a58cb707214a59f8876176cf82fceb99364971c7c0896e8b62c0544463ff101983c2045981ccd9173eb33ba18483ed915bd11ea950db3a8787c105263242e3a64c748b8b1a5947880c5bf3896e08b4b9916a39fd70c2ff8bd041a2b18e251d16a276e38100a613ea96a86cb3652dcc83f2d31cd9f8b79e42541a66752d191436cf5b5d8350ee7835cdb122855392c1da5c33fda12ad1028f2806861a2ab9c63785fd11e220346322c250936ab819254734a8dc9241971ac90cda6696adb90d1e327dc977841aba38324c8fb2092784942003a0808e5546d034592f03bacc19e3138c9070ccea80a933d536c49e4771091af8a70207d474574c64b9f1c8e47224174061117e98c18897a7b1b3c4478c6558c321a89a84b6c508947cb61c89204fbca43bcaa1d688f768b02e50babebf0c5fb8962b2355973c4193fa92e0ce4b9f8473e154828c986bf63e1cd985c6f0462c9b4374594d226c5e99b8a844978db8dd2839e27138aacf75e917635cec4b407a54f184c22f62981b9f4552fb334ff2b7ff68b470fd61b993c32581cc0f39881a5a6a769a60297f4b0579acbf52a8abb143885886245ca2636e20498959e4f2857ab96706e6409c4164ba88c7193e568e4446120215a6d8499c6b4bc559628a9f481c7db51e2e10df1f4339a647b4ccc0405b79f70a90ca9a8ad07789222ba6e66c3aff42b61baa637af15126c88b2e210a7cad9cb08cbb5123a7f9bb4ad63daaea6b43f9aaba561212823cb898a676c967b2d64f4b6333439f8993bd7b19687248926e077a9700431a59157b9668ee022b6d31343f15c08f14488877dfb30a552c06f96a16f354b9a3f19090b32a043b43256ba5b1088b56a4125588c8746d4099ea21c4f33ad8c5c7c32286dee2ca76fc2651d57aee9d847824ac609b5bfd5c87316c2afe0e153d6326af89987ecb70cf0a0a77fa000e0e0acc2685e2317429c3a7513f42873cb98f669703ae9146919226db58d6c2b93b6f50c7cdab677b505945a0f2523886c1b82a6a7cc7eba9251096d88360d7ef6473acbcd359a0d20414b95c209b2413b1483a3a061386377b28e3896bcd8c5e2692681cc803e1694efb6ce353082ffca4079ea9bb7b2025bcb68990466ed2803ab11516d80325dc4cde3da9e020653e084c45f837c88711df3aa6075741c1283121c8b1c691013969a62b2563e556206cf0810848691c7c408d018617a7300ad943e189a9b44512ef13b669831392f1329e2ac7c623aa044223079139b7f1c213e93682ed86165468377d40884310163a5539f27745e667adf506896ba933b002e4d50b2497ecff09d0bbca4f7e6f9db9e10c643d23701bd6385e163cf71c1e919a6e20a"
      in
      let randomness =
        hex "4e77596168711e913965d8175ac3bd76aab08b7f9385a02ae883cf6c6e17dd81"
      in
      let ct, secret =
        get (Bindings.octez_libcrux_ml_kem_768_encapsulate pk randomness)
      in
      Check.(
        digest ct
        = "6aa5618fa7e32446603b9b828f0367fde929305f422d29fbbd5e36e98c94f07c")
        Check.string
        ~error_msg:"NIST ciphertext mismatch: %L <> %R" ;
      Check.(
        Hex.show (Hex.of_bytes secret)
        = "79d74f6c6c2d916bec47bd828fd9b67295a37f54927fab1263c0d122f1c6f1ed")
        Check.string
        ~error_msg:"NIST shared secret mismatch: %L <> %R")
