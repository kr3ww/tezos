(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Bindings = Octez_rust_lean_multisig

let xmss_secret_key_size = 28

let xmss_public_key_size = 31

let xmss_signature_size = 2322

let seed_size = 20

let message_size = 32

let generate_random_bytes size =
  Bytes.init size (fun _ -> char_of_int (Random.int 256))

let key_pair_equivalence name secret_key public_key secret_key_bytes
    public_key_bytes =
  Alcotest.(check bytes)
    (Printf.sprintf "secret key: %s equivalent to key_gen" name)
    (Bindings.octez_lean_multisig_secret_key_to_bytes secret_key)
    secret_key_bytes ;
  Alcotest.(check bytes)
    (Printf.sprintf "public key: %s equivalent to key_gen" name)
    (Bindings.octez_lean_multisig_public_key_to_bytes public_key)
    public_key_bytes

let test_key_gen () =
  let seed = generate_random_bytes seed_size in
  let slot_start = 0l in
  let slot_end = 31l in

  let secret_key, public_key =
    match Bindings.octez_lean_multisig_key_gen seed slot_start slot_end with
    | Ok pair -> pair
    | Error err -> Alcotest.failf "key_gen: generation failed: %s" err
  in

  (* Convert keys to bytes and verify sizes *)
  let secret_key_bytes =
    Bindings.octez_lean_multisig_secret_key_to_bytes secret_key
  in
  let public_key_bytes =
    Bindings.octez_lean_multisig_public_key_to_bytes public_key
  in
  Alcotest.(check int)
    "secret key size"
    xmss_secret_key_size
    (Bytes.length secret_key_bytes) ;
  Alcotest.(check int)
    "public key size"
    xmss_public_key_size
    (Bytes.length public_key_bytes) ;

  (* Check the keys produced from the same seed and slot range by
     `key_gen_opt` *)
  (match Bindings.octez_lean_multisig_key_gen_opt seed slot_start slot_end with
  | None -> Alcotest.failf "key_gen_opt: generation failed"
  | Some (secret_key, public_key) ->
      key_pair_equivalence
        "key_gen_opt"
        secret_key
        public_key
        secret_key_bytes
        public_key_bytes) ;

  (* Initialise keys from bytes *)
  match
    ( Bindings.octez_lean_multisig_secret_key_of_bytes secret_key_bytes,
      Bindings.octez_lean_multisig_public_key_of_bytes public_key_bytes )
  with
  | Ok _secret_key, Ok _public_key -> Lwt.return_unit
  | Error err, _ ->
      Alcotest.failf "Initialising secret key from bytes failed: %s" err
  | _, Error err ->
      Alcotest.failf "Initialising public key from bytes failed: %s" err

let test_sign () =
  let seed = generate_random_bytes seed_size in

  let secret_key, public_key =
    match Bindings.octez_lean_multisig_key_gen seed 0l 31l with
    | Ok pair -> pair
    | Error err -> Alcotest.failf "Key generation failed: %s" err
  in

  let message = generate_random_bytes message_size in
  let slot = 5l in

  match
    ( Bindings.octez_lean_multisig_sign secret_key message slot,
      Bindings.octez_lean_multisig_sign_opt secret_key message slot )
  with
  | Error err, _ -> Alcotest.failf "sign failed: %s" err
  | _, None -> Alcotest.failf "sign_opt failed"
  | Ok signature1, Some signature2 -> (
      let signature_bytes1 =
        Bindings.octez_lean_multisig_signature_to_bytes signature1
      in
      let signature_bytes2 =
        Bindings.octez_lean_multisig_signature_to_bytes signature2
      in

      (* sign and sign_opt sample fresh randomness internally, so the
         signatures are not byte-equal; instead, check that both verify
         under the same public key. *)
      Alcotest.(check bool)
        "sign signature verifies"
        true
        (Bindings.octez_lean_multisig_verify_b
           public_key
           message
           slot
           signature1) ;

      Alcotest.(check bool)
        "sign_opt signature verifies"
        true
        (Bindings.octez_lean_multisig_verify_b
           public_key
           message
           slot
           signature2) ;

      Alcotest.(check int)
        "sign signature size"
        xmss_signature_size
        (Bytes.length signature_bytes1) ;

      Alcotest.(check int)
        "sign_opt signature size"
        xmss_signature_size
        (Bytes.length signature_bytes2) ;

      match
        ( Bindings.octez_lean_multisig_signature_of_bytes signature_bytes1,
          Bindings.octez_lean_multisig_signature_of_bytes signature_bytes2 )
      with
      | Ok _signature1, Ok _signature2 -> Lwt.return_unit
      | Error err, _ ->
          Alcotest.failf "Initialising sign signature from bytes failed: %s" err
      | _, Error err ->
          Alcotest.failf
            "Initialising sign_opt signature from bytes failed: %s"
            err)

let test_verify () =
  let seed = generate_random_bytes seed_size in

  let secret_key, public_key =
    match Bindings.octez_lean_multisig_key_gen seed 0l 31l with
    | Ok pair -> pair
    | Error err -> Alcotest.failf "Key generation failed: %s" err
  in

  let message = generate_random_bytes message_size in
  let slot = 5l in

  match Bindings.octez_lean_multisig_sign secret_key message slot with
  | Error err -> Alcotest.failf "Signing failed: %s" err
  | Ok signature -> (
      Alcotest.(check bool)
        "verify_b"
        true
        (Bindings.octez_lean_multisig_verify_b
           public_key
           message
           slot
           signature) ;
      match
        Bindings.octez_lean_multisig_verify public_key message slot signature
      with
      | Ok () -> Lwt.return_unit
      | Error err -> Alcotest.failf "Verification failed: %s" err)

let test_verify_invalid_signature () =
  let seed = generate_random_bytes seed_size in

  let secret_key, public_key =
    match Bindings.octez_lean_multisig_key_gen seed 0l 31l with
    | Ok pair -> pair
    | Error err -> Alcotest.failf "Key generation failed: %s" err
  in

  (* Sign two different messages *)
  let message1 = generate_random_bytes message_size in
  let message2 = generate_random_bytes message_size in
  let slot = 5l in

  match
    ( Bindings.octez_lean_multisig_sign secret_key message1 slot,
      Bindings.octez_lean_multisig_sign secret_key message2 slot )
  with
  | Error err, _ -> Alcotest.failf "Signing message1 failed: %s" err
  | _, Error err -> Alcotest.failf "Signing message2 failed: %s" err
  | Ok _signature1, Ok signature2 -> (
      (* Try to verify message1 with signature2 *)
      match
        Bindings.octez_lean_multisig_verify public_key message1 slot signature2
      with
      | Ok () ->
          Alcotest.failf "Verification should have failed with wrong signature"
      | Error _ -> Lwt.return_unit)

let test_verify_invalid_slot () =
  let seed = generate_random_bytes seed_size in

  let secret_key, public_key =
    match Bindings.octez_lean_multisig_key_gen seed 0l 31l with
    | Ok pair -> pair
    | Error err -> Alcotest.failf "Key generation failed: %s" err
  in

  let message = generate_random_bytes message_size in
  let slot1 = 5l in
  let slot2 = 6l in

  match Bindings.octez_lean_multisig_sign secret_key message slot1 with
  | Error err -> Alcotest.failf "Signing failed: %s" err
  | Ok signature -> (
      (* Try to verify with a different slot in the same valid range *)
      match
        Bindings.octez_lean_multisig_verify public_key message slot2 signature
      with
      | Ok () ->
          Alcotest.failf "Verification should have failed with wrong slot"
      | Error _ -> Lwt.return_unit)

(* Test that key_gen(_opt), sign(_opt) and verify(_b) reject negative
   slots (avoiding the silent i32 -> u32 reinterpretation). *)
let test_negative_slot () =
  let seed = generate_random_bytes seed_size in

  (* key_gen(_opt) rejects negative slot bounds *)
  if Bindings.octez_lean_multisig_key_gen seed (-1l) 31l |> Result.is_ok then
    Alcotest.failf "key_gen should have failed (negative slot_start)" ;
  if Bindings.octez_lean_multisig_key_gen seed 0l (-1l) |> Result.is_ok then
    Alcotest.failf "key_gen should have failed (negative slot_end)" ;
  if Bindings.octez_lean_multisig_key_gen_opt seed (-1l) 31l |> Option.is_some
  then Alcotest.failf "key_gen_opt should have failed (negative slot_start)" ;
  if Bindings.octez_lean_multisig_key_gen_opt seed 0l (-1l) |> Option.is_some
  then Alcotest.failf "key_gen_opt should have failed (negative slot_end)" ;

  let secret_key, public_key =
    match Bindings.octez_lean_multisig_key_gen seed 0l 31l with
    | Ok pair -> pair
    | Error err -> Alcotest.failf "Key generation failed: %s" err
  in

  let message = generate_random_bytes message_size in
  let signature =
    match Bindings.octez_lean_multisig_sign secret_key message 0l with
    | Ok signature -> signature
    | Error err -> Alcotest.failf "Signing for test setup failed: %s" err
  in

  (* sign(_opt) rejects negative slot *)
  if Bindings.octez_lean_multisig_sign secret_key message (-1l) |> Result.is_ok
  then Alcotest.failf "sign should have failed (negative slot)" ;
  if
    Bindings.octez_lean_multisig_sign_opt secret_key message (-1l)
    |> Option.is_some
  then Alcotest.failf "sign_opt should have failed (negative slot)" ;

  (* verify(_b) rejects negative slot *)
  if
    Bindings.octez_lean_multisig_verify public_key message (-1l) signature
    |> Result.is_ok
  then Alcotest.failf "verify should have failed (negative slot)" ;
  if Bindings.octez_lean_multisig_verify_b public_key message (-1l) signature
  then Alcotest.failf "verify_b should have failed (negative slot)" ;

  Lwt.return_unit

(* Test that buffer sizes are validated for the following functions and buffers:
   - key_gen(_opt): seed
   - sign(_opt): message
   - verify: message
   - public_key_of_bytes(_opt): bytes
   - secret_key_of_bytes(_opt): bytes
   - signature_of_bytes(_opt): bytes

   Also checks that key_gen rejects slot_start > slot_end, and that
   secret_key_of_bytes rejects an embedded slot range with the same
   constraint violation. *)
let test_invalid_buffer_lengths () =
  let invalid_seed = generate_random_bytes (seed_size + 1) in

  (* Test `key_gen` with invalid seed size *)
  if Bindings.octez_lean_multisig_key_gen invalid_seed 0l 31l |> Result.is_ok
  then Alcotest.failf "key_gen should have failed (invalid seed size)" ;

  (* Test `key_gen_opt` with invalid seed size *)
  if
    Bindings.octez_lean_multisig_key_gen_opt invalid_seed 0l 31l
    |> Option.is_some
  then Alcotest.failf "key_gen_opt should have failed (invalid seed size)" ;

  let seed = generate_random_bytes seed_size in

  (* Test `key_gen` rejects slot_start > slot_end *)
  if Bindings.octez_lean_multisig_key_gen seed 31l 0l |> Result.is_ok then
    Alcotest.failf "key_gen should have failed (slot_start > slot_end)" ;

  (* Test `key_gen_opt` rejects slot_start > slot_end *)
  if Bindings.octez_lean_multisig_key_gen_opt seed 31l 0l |> Option.is_some then
    Alcotest.failf "key_gen_opt should have failed (slot_start > slot_end)" ;

  let secret_key, public_key =
    match Bindings.octez_lean_multisig_key_gen seed 0l 31l with
    | Ok pair -> pair
    | Error err -> Alcotest.failf "Key generation failed: %s" err
  in

  (* Test `sign` with invalid message size *)
  let invalid_message = generate_random_bytes (message_size + 1) in
  if
    Bindings.octez_lean_multisig_sign secret_key invalid_message 0l
    |> Result.is_ok
  then Alcotest.failf "sign should have failed (invalid message size)" ;

  (* Test `sign_opt` with invalid message size *)
  if
    Bindings.octez_lean_multisig_sign_opt secret_key invalid_message 0l
    |> Option.is_some
  then Alcotest.failf "sign_opt should have failed (invalid message size)" ;

  (* Test `verify` with invalid message size *)
  let message = generate_random_bytes message_size in
  let signature =
    match Bindings.octez_lean_multisig_sign secret_key message 0l with
    | Ok signature -> signature
    | Error err -> Alcotest.failf "Signing for test setup failed: %s" err
  in
  if
    Bindings.octez_lean_multisig_verify public_key invalid_message 0l signature
    |> Result.is_ok
  then Alcotest.failf "verify should have failed (invalid message size)" ;

  let invalid_public_key_bytes =
    generate_random_bytes (xmss_public_key_size + 1)
  in

  (* Test `public_key_of_bytes` with invalid input buffer size *)
  if
    Bindings.octez_lean_multisig_public_key_of_bytes invalid_public_key_bytes
    |> Result.is_ok
  then
    Alcotest.failf "public_key_of_bytes should have failed (invalid input size)" ;

  (* Test `public_key_of_bytes_opt` with invalid input buffer size *)
  if
    Bindings.octez_lean_multisig_public_key_of_bytes_opt
      invalid_public_key_bytes
    |> Option.is_some
  then
    Alcotest.failf
      "public_key_of_bytes_opt should have failed (invalid input size)" ;

  let invalid_secret_key_bytes =
    generate_random_bytes (xmss_secret_key_size + 1)
  in

  (* Test `secret_key_of_bytes` with invalid input buffer size *)
  if
    Bindings.octez_lean_multisig_secret_key_of_bytes invalid_secret_key_bytes
    |> Result.is_ok
  then
    Alcotest.failf "secret_key_of_bytes should have failed (invalid input size)" ;

  (* Test `secret_key_of_bytes_opt` with invalid input buffer size *)
  if
    Bindings.octez_lean_multisig_secret_key_of_bytes_opt
      invalid_secret_key_bytes
    |> Option.is_some
  then
    Alcotest.failf
      "secret_key_of_bytes_opt should have failed (invalid input size)" ;

  (* Test `secret_key_of_bytes` rejects an embedded slot_start > slot_end *)
  let valid_secret_key_bytes =
    Bindings.octez_lean_multisig_secret_key_to_bytes secret_key
  in
  let bad_range = Bytes.copy valid_secret_key_bytes in
  Bytes.set_int32_le bad_range seed_size 31l ;
  Bytes.set_int32_le bad_range (seed_size + 4) 0l ;
  if Bindings.octez_lean_multisig_secret_key_of_bytes bad_range |> Result.is_ok
  then
    Alcotest.failf
      "secret_key_of_bytes should have failed (slot_start > slot_end)" ;
  if
    Bindings.octez_lean_multisig_secret_key_of_bytes_opt bad_range
    |> Option.is_some
  then
    Alcotest.failf
      "secret_key_of_bytes_opt should have failed (slot_start > slot_end)" ;

  let invalid_signature_bytes =
    generate_random_bytes (xmss_signature_size + 1)
  in

  (* Test `signature_of_bytes` with invalid input buffer size *)
  if
    Bindings.octez_lean_multisig_signature_of_bytes invalid_signature_bytes
    |> Result.is_ok
  then
    Alcotest.failf "signature_of_bytes should have failed (invalid input size)" ;

  (* Test `signature_of_bytes_opt` with invalid input buffer size *)
  if
    Bindings.octez_lean_multisig_signature_of_bytes_opt invalid_signature_bytes
    |> Option.is_some
  then
    Alcotest.failf
      "signature_of_bytes_opt should have failed (invalid input size)" ;

  Lwt.return_unit

(* `octez_lean_multisig_*_of_bytes(_opt)` reject non-canonical encodings:
   buffers whose little-endian integer exceeds P^N for the target limb
   count. All-0xFF buffers (max representable in the byte length) sit
   above the canonical range for both 31-byte public keys (P^8 < 2^248)
   and 2322-byte signatures (P^599 < 2^18569 < 2^18576). Without this
   check, the high overflow would be silently dropped and the resulting
   key/signature would not round-trip back to the input bytes. *)
let test_non_canonical_encoding () =
  let pk_bytes = Bytes.make xmss_public_key_size '\xff' in
  if Bindings.octez_lean_multisig_public_key_of_bytes pk_bytes |> Result.is_ok
  then Alcotest.failf "public_key_of_bytes accepted non-canonical encoding" ;
  if
    Bindings.octez_lean_multisig_public_key_of_bytes_opt pk_bytes
    |> Option.is_some
  then Alcotest.failf "public_key_of_bytes_opt accepted non-canonical encoding" ;

  let sig_bytes = Bytes.make xmss_signature_size '\xff' in
  if Bindings.octez_lean_multisig_signature_of_bytes sig_bytes |> Result.is_ok
  then Alcotest.failf "signature_of_bytes accepted non-canonical encoding" ;
  if
    Bindings.octez_lean_multisig_signature_of_bytes_opt sig_bytes
    |> Option.is_some
  then Alcotest.failf "signature_of_bytes_opt accepted non-canonical encoding" ;

  Lwt.return_unit

