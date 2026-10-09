(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Arthur Breitman                               *)
(*                                                                           *)
(*****************************************************************************)

module Bindings = Octez_libcrux_ml_dsa
module X25519 = Hacl_star.EverCrypt.Curve25519
module Hkdf = Hacl_star.Hacl.HKDF_SHA2_256

type initiator = {
  x25519_secret : bytes;
  mlkem_secret : Bindings.ml_kem768_secret_key;
}

type shared_secret = bytes

let initiator_share_size = 1184 + 32

let responder_share_size = 1088 + 32

let erase bytes = Bytes.fill bytes 0 (Bytes.length bytes) '\000'

let with_randomness size f =
  match Hacl_star.Hacl.RandomBuffer.randombytes ~size with
  | None -> Error "Unable to obtain randomness for X25519MLKEM768"
  | Some randomness ->
      Fun.protect ~finally:(fun () -> erase randomness) (fun () -> f randomness)

let destroy {x25519_secret; mlkem_secret} =
  erase x25519_secret ;
  Bindings.octez_libcrux_ml_kem_768_destroy mlkem_secret

let initiate () =
  let open Error_monad.Result_syntax in
  with_randomness 32 (fun sk ->
      let* mlkem_secret, mlkem_public =
        with_randomness 64 Bindings.octez_libcrux_ml_kem_768_generate
      in
      let x25519_public = X25519.secret_to_public ~sk in
      Ok
        ( {x25519_secret = Bytes.copy sk; mlkem_secret},
          Bytes.cat mlkem_public x25519_public ))

let combine mlkem_secret x25519_secret =
  let secret = Bytes.cat mlkem_secret x25519_secret in
  erase mlkem_secret ;
  erase x25519_secret ;
  secret

let respond share =
  let open Error_monad.Result_syntax in
  if Bytes.length share <> initiator_share_size then
    Error "Invalid X25519MLKEM768 initiator share length"
  else
    with_randomness 32 (fun sk ->
        let pk = Bytes.sub share 1184 32 in
        match X25519.ecdh ~sk ~pk with
        | None -> Error "Invalid X25519 public key"
        | Some x25519_secret ->
            Fun.protect
              ~finally:(fun () -> erase x25519_secret)
              (fun () ->
                let* ciphertext, mlkem_secret =
                  with_randomness 32 (fun randomness ->
                      Bindings.octez_libcrux_ml_kem_768_encapsulate
                        (Bytes.sub share 0 1184)
                        randomness)
                in
                let reply =
                  Bytes.cat ciphertext (X25519.secret_to_public ~sk)
                in
                Ok (reply, combine mlkem_secret x25519_secret)))

let complete state share =
  let open Error_monad.Result_syntax in
  Fun.protect
    ~finally:(fun () -> destroy state)
    (fun () ->
      if Bytes.length share <> responder_share_size then
        Error "Invalid X25519MLKEM768 responder share length"
      else
        let pk = Bytes.sub share 1088 32 in
        match X25519.ecdh ~sk:state.x25519_secret ~pk with
        | None -> Error "Invalid X25519 public key"
        | Some x25519_secret ->
            Fun.protect
              ~finally:(fun () -> erase x25519_secret)
              (fun () ->
                let* mlkem_secret =
                  Bindings.octez_libcrux_ml_kem_768_decapsulate
                    state.mlkem_secret
                    (Bytes.sub share 0 1088)
                in
                Ok (combine mlkem_secret x25519_secret)))

let derive_channel_key secret ~transcript =
  let salt =
    Hacl_star.Hacl.SHA2_256.hash (Bytes.concat Bytes.empty transcript)
  in
  let prk = Hkdf.extract ~salt ~ikm:secret in
  erase secret ;
  let key =
    Hkdf.expand
      ~prk
      ~info:(Bytes.of_string "octez-p2p-x25519mlkem768-v2")
      ~size:32
  in
  erase prk ;
  let result = Crypto_box.channel_key_of_bytes key in
  erase key ;
  match result with
  | Some key -> Ok key
  | None -> Error "Invalid X25519MLKEM768 channel key length"
