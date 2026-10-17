(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Arthur Breitman                              *)
(*                                                                           *)
(*****************************************************************************)

open Octez_ml_kem
module X25519 = Hacl.X25519
module Hkdf = Hacl.Hash.SHA256.HKDF

type initiator = {x25519_secret : bytes; mlkem_secret : Ml_kem_768.secret_key}

type shared_secret = bytes

let initiator_share_size = Ml_kem_768.public_key_size + X25519.size

let responder_share_size = Ml_kem_768.ciphertext_size + X25519.size

let erase bytes = Bytes.fill bytes 0 (Bytes.length bytes) '\000'

let with_randomness size f =
  let randomness = Rand.generate size in
  Fun.protect ~finally:(fun () -> erase randomness) (fun () -> f randomness)

let destroy {x25519_secret; mlkem_secret} =
  erase x25519_secret ;
  Ml_kem_768.destroy mlkem_secret

let initiate () =
  let open Error_monad.Result_syntax in
  with_randomness X25519.size (fun sk ->
      let* mlkem_secret, mlkem_public =
        with_randomness Ml_kem_768.key_gen_randomness_size (fun seed ->
            Ml_kem_768.generate_key_pair ~seed)
      in
      let x25519_public = X25519.public_of_secret sk in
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
    with_randomness X25519.size (fun sk ->
        let pk = Bytes.sub share Ml_kem_768.public_key_size X25519.size in
        match X25519.dh ~sk ~pk with
        | None -> Error "Invalid X25519 public key"
        | Some x25519_secret ->
            Fun.protect
              ~finally:(fun () -> erase x25519_secret)
              (fun () ->
                let* ciphertext, mlkem_secret =
                  with_randomness
                    Ml_kem_768.encapsulation_randomness_size
                    (fun randomness ->
                      Ml_kem_768.encapsulate
                        ~randomness
                        (Bytes.sub share 0 Ml_kem_768.public_key_size))
                in
                let reply = Bytes.cat ciphertext (X25519.public_of_secret sk) in
                Ok (reply, combine mlkem_secret x25519_secret)))

let complete state share =
  let open Error_monad.Result_syntax in
  Fun.protect
    ~finally:(fun () -> destroy state)
    (fun () ->
      if Bytes.length share <> responder_share_size then
        Error "Invalid X25519MLKEM768 responder share length"
      else
        let pk = Bytes.sub share Ml_kem_768.ciphertext_size X25519.size in
        match X25519.dh ~sk:state.x25519_secret ~pk with
        | None -> Error "Invalid X25519 public key"
        | Some x25519_secret ->
            Fun.protect
              ~finally:(fun () -> erase x25519_secret)
              (fun () ->
                let* mlkem_secret =
                  Ml_kem_768.decapsulate
                    state.mlkem_secret
                    (Bytes.sub share 0 Ml_kem_768.ciphertext_size)
                in
                Ok (combine mlkem_secret x25519_secret)))

let derive_channel_key secret ~transcript =
  let salt = Hacl.Hash.SHA256.digest (Bytes.concat Bytes.empty transcript) in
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
