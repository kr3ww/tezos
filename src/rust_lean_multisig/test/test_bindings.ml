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

(* === XMSS Aggregate Signature Scheme === *)

(* Build a fresh XMSS keypair valid for slots [slot, slot+1]. The slot
   range matches the upstream benchmark layout (one slot past `slot`), to
   keep the Merkle tree small and tests fast. *)
let make_signer ~slot =
  let seed = generate_random_bytes seed_size in
  match Bindings.octez_lean_multisig_key_gen seed slot (Int32.add slot 1l) with
  | Ok pair -> pair
  | Error err -> Alcotest.failf "Key generation failed: %s" err

(* Sign `message` at `slot` with `sk`. *)
let sign_msg ~slot sk message =
  match Bindings.octez_lean_multisig_sign sk message slot with
  | Ok sg -> sg
  | Error err -> Alcotest.failf "Signing failed: %s" err

(* Build a fresh (pk, sig) pair signing `message` at `slot`, suitable for
   feeding into the aggregator as a `raw` entry. *)
let make_raw_xmss ~slot ~message =
  let sk, pk = make_signer ~slot in
  (pk, sign_msg ~slot sk message)

(* Aggregate `raw` (with no children) at `slot` and `message`, returning
   the combined-keys list (sorted, deduplicated by upstream) and the
   aggregated proof. The list shape is what the FFI expects when
   re-feeding this result as a child of another aggregation. *)
let aggregate_batch ~slot ~message ~log_inv_rate raw =
  match
    Bindings.octez_lean_multisig_aggregate [] raw message slot log_inv_rate
  with
  | Ok (pks, agg) -> (Array.to_list pks, agg)
  | Error err -> Alcotest.failf "aggregate failed: %s" err

(* Round-trip: setup the prover, aggregate three fresh signatures on the
   same message and slot with no children, verify the aggregate, round-
   trip through bytes, and verify again. *)
let test_aggregate_round_trip () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let slot = 5l in
  let log_inv_rate = 2 in
  let message = generate_random_bytes message_size in
  let raw =
    [
      make_raw_xmss ~slot ~message;
      make_raw_xmss ~slot ~message;
      make_raw_xmss ~slot ~message;
    ]
  in
  let pks, agg =
    match
      Bindings.octez_lean_multisig_aggregate [] raw message slot log_inv_rate
    with
    | Ok r -> r
    | Error err -> Alcotest.failf "aggregate failed: %s" err
  in
  Alcotest.(check int)
    "aggregate returns three combined pks"
    3
    (Array.length pks) ;
  let pks_list = Array.to_list pks in
  Alcotest.(check bool)
    "verify_aggregate_b accepts valid aggregate"
    true
    (Bindings.octez_lean_multisig_verify_aggregate_b pks_list agg message slot) ;
  (match
     Bindings.octez_lean_multisig_verify_aggregate pks_list agg message slot
   with
  | Ok () -> ()
  | Error err -> Alcotest.failf "verify_aggregate failed: %s" err) ;
  let agg_bytes = Bindings.octez_lean_multisig_aggregated_proof_to_bytes agg in
  Alcotest.(check bool)
    "aggregated proof bytes are non-empty"
    true
    (Bytes.length agg_bytes > 0) ;
  let agg' =
    match Bindings.octez_lean_multisig_aggregated_proof_of_bytes agg_bytes with
    | Ok agg' -> agg'
    | Error err -> Alcotest.failf "aggregated_proof_of_bytes failed: %s" err
  in
  (match
     Bindings.octez_lean_multisig_verify_aggregate pks_list agg' message slot
   with
  | Ok () -> ()
  | Error err ->
      Alcotest.failf "verify_aggregate after deserialise failed: %s" err) ;
  Lwt.return_unit

(* Recursive aggregation, disjoint children: aggregate two non-overlapping
   batches into separate leaf proofs, then combine them as `children` of a
   new aggregation with no fresh `raw` entries. Exercises the
   `n_recursions > 0` code path and the bytecode-claim sumcheck reduction. *)
let test_aggregate_recursive_disjoint () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let slot = 5l in
  let log_inv_rate = 2 in
  let message = generate_random_bytes message_size in
  let raw_a = [make_raw_xmss ~slot ~message; make_raw_xmss ~slot ~message] in
  let raw_b = [make_raw_xmss ~slot ~message] in
  let pks_a, agg_a = aggregate_batch ~slot ~message ~log_inv_rate raw_a in
  let pks_b, agg_b = aggregate_batch ~slot ~message ~log_inv_rate raw_b in
  let children = [(pks_a, agg_a); (pks_b, agg_b)] in
  let pks_combined, agg_combined =
    match
      Bindings.octez_lean_multisig_aggregate
        children
        []
        message
        slot
        log_inv_rate
    with
    | Ok r -> r
    | Error err ->
        Alcotest.failf "recursive aggregate (disjoint) failed: %s" err
  in
  Alcotest.(check int)
    "disjoint recursive: combined pubkey count is sum of children"
    3
    (Array.length pks_combined) ;
  let pks_combined_list = Array.to_list pks_combined in
  (match
     Bindings.octez_lean_multisig_verify_aggregate
       pks_combined_list
       agg_combined
       message
       slot
   with
  | Ok () -> ()
  | Error err -> Alcotest.failf "verify recursive (disjoint) failed: %s" err) ;
  Lwt.return_unit

(* Recursive aggregation with a child + fresh raw signatures merged in
   the final round. Production aggregation trees typically have this
   shape. *)
let test_aggregate_recursive_mixed () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let slot = 5l in
  let log_inv_rate = 2 in
  let message = generate_random_bytes message_size in
  let raw_child =
    [make_raw_xmss ~slot ~message; make_raw_xmss ~slot ~message]
  in
  let pks_child, agg_child =
    aggregate_batch ~slot ~message ~log_inv_rate raw_child
  in
  let raw_extra = [make_raw_xmss ~slot ~message] in
  let pks_combined, agg_combined =
    match
      Bindings.octez_lean_multisig_aggregate
        [(pks_child, agg_child)]
        raw_extra
        message
        slot
        log_inv_rate
    with
    | Ok r -> r
    | Error err -> Alcotest.failf "recursive aggregate (mixed) failed: %s" err
  in
  Alcotest.(check int)
    "mixed recursive: combined pubkey count is child + raw"
    3
    (Array.length pks_combined) ;
  let pks_combined_list = Array.to_list pks_combined in
  (match
     Bindings.octez_lean_multisig_verify_aggregate
       pks_combined_list
       agg_combined
       message
       slot
   with
  | Ok () -> ()
  | Error err -> Alcotest.failf "verify recursive (mixed) failed: %s" err) ;
  Lwt.return_unit

(* Recursive aggregation, overlapping children: two children share a
   public key, reusing the same XMSS signature in both batches. XMSS is
   stateful, so signing twice with the same (secret key, slot) would be
   insecure; reusing one signature is both safe and the realistic shape
   of overlapping aggregation inputs. Exercises the `dup_pub_keys`
   deduplication path in upstream aggregation. *)
let test_aggregate_recursive_overlapping () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let slot = 5l in
  let log_inv_rate = 2 in
  let message = generate_random_bytes message_size in
  let sk_a, pk_a = make_signer ~slot in
  let sk_b, pk_b = make_signer ~slot in
  let sk_c, pk_c = make_signer ~slot in
  let sig_a = sign_msg ~slot sk_a message in
  let raw_left = [(pk_a, sig_a); (pk_b, sign_msg ~slot sk_b message)] in
  let raw_right = [(pk_a, sig_a); (pk_c, sign_msg ~slot sk_c message)] in
  let pks_left, agg_left =
    aggregate_batch ~slot ~message ~log_inv_rate raw_left
  in
  let pks_right, agg_right =
    aggregate_batch ~slot ~message ~log_inv_rate raw_right
  in
  let children = [(pks_left, agg_left); (pks_right, agg_right)] in
  let pks_combined, agg_combined =
    match
      Bindings.octez_lean_multisig_aggregate
        children
        []
        message
        slot
        log_inv_rate
    with
    | Ok r -> r
    | Error err ->
        Alcotest.failf "recursive aggregate (overlapping) failed: %s" err
  in
  Alcotest.(check int)
    "overlapping recursive: combined pubkeys deduped to 3"
    3
    (Array.length pks_combined) ;
  let pks_combined_list = Array.to_list pks_combined in
  (match
     Bindings.octez_lean_multisig_verify_aggregate
       pks_combined_list
       agg_combined
       message
       slot
   with
  | Ok () -> ()
  | Error err -> Alcotest.failf "verify recursive (overlapping) failed: %s" err) ;
  Lwt.return_unit

(* Soundness: a valid aggregate over `message` must not verify against a
   different message. *)
let test_verify_aggregate_wrong_message () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let slot = 5l in
  let log_inv_rate = 2 in
  let message = generate_random_bytes message_size in
  let raw = [make_raw_xmss ~slot ~message; make_raw_xmss ~slot ~message] in
  let pks, agg = aggregate_batch ~slot ~message ~log_inv_rate raw in
  let wrong_message = generate_random_bytes message_size in
  if Bytes.equal wrong_message message then
    Alcotest.failf "wrong_message accidentally equals message" ;
  if Bindings.octez_lean_multisig_verify_aggregate_b pks agg wrong_message slot
  then Alcotest.failf "verify_aggregate_b accepted a wrong message" ;
  (match
     Bindings.octez_lean_multisig_verify_aggregate pks agg wrong_message slot
   with
  | Ok () -> Alcotest.failf "verify_aggregate accepted a wrong message"
  | Error _ -> ()) ;
  Lwt.return_unit

(* Soundness: a valid aggregate at `slot` must not verify at a different
   slot, even one inside the original signers' key range. *)
let test_verify_aggregate_wrong_slot () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let slot = 5l in
  let other_slot = 6l in
  let log_inv_rate = 2 in
  let message = generate_random_bytes message_size in
  let raw = [make_raw_xmss ~slot ~message; make_raw_xmss ~slot ~message] in
  let pks, agg = aggregate_batch ~slot ~message ~log_inv_rate raw in
  if Bindings.octez_lean_multisig_verify_aggregate_b pks agg message other_slot
  then Alcotest.failf "verify_aggregate_b accepted a wrong slot" ;
  (match
     Bindings.octez_lean_multisig_verify_aggregate pks agg message other_slot
   with
  | Ok () -> Alcotest.failf "verify_aggregate accepted a wrong slot"
  | Error _ -> ()) ;
  Lwt.return_unit

(* Soundness: a valid aggregate over one set of signers must not verify
   against an unrelated set of pubkeys. We aggregate two disjoint
   batches and cross-verify (proof from batch A, pubkeys from batch B). *)
let test_verify_aggregate_wrong_pubkeys () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let slot = 5l in
  let log_inv_rate = 2 in
  let message = generate_random_bytes message_size in
  let raw_a = [make_raw_xmss ~slot ~message; make_raw_xmss ~slot ~message] in
  let raw_b = [make_raw_xmss ~slot ~message; make_raw_xmss ~slot ~message] in
  let _pks_a, agg_a = aggregate_batch ~slot ~message ~log_inv_rate raw_a in
  let pks_b, _agg_b = aggregate_batch ~slot ~message ~log_inv_rate raw_b in
  if Bindings.octez_lean_multisig_verify_aggregate_b pks_b agg_a message slot
  then Alcotest.failf "verify_aggregate_b accepted an unrelated pubkey set" ;
  (match
     Bindings.octez_lean_multisig_verify_aggregate pks_b agg_a message slot
   with
  | Ok () -> Alcotest.failf "verify_aggregate accepted an unrelated pubkey set"
  | Error _ -> ()) ;
  Lwt.return_unit

(* Soundness: tampering with a serialised aggregate by flipping a byte
   must lead to rejection — either at deserialisation (postcard/lz4
   detects corruption) or at the subsequent `verify_aggregate`. *)
let test_aggregated_proof_tampered_bytes () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let slot = 5l in
  let log_inv_rate = 2 in
  let message = generate_random_bytes message_size in
  let raw = [make_raw_xmss ~slot ~message; make_raw_xmss ~slot ~message] in
  let pks, agg = aggregate_batch ~slot ~message ~log_inv_rate raw in
  let bytes = Bindings.octez_lean_multisig_aggregated_proof_to_bytes agg in
  let tampered = Bytes.copy bytes in
  let mid = Bytes.length tampered / 2 in
  Bytes.set_uint8 tampered mid (Bytes.get_uint8 tampered mid lxor 0xff) ;
  (match Bindings.octez_lean_multisig_aggregated_proof_of_bytes tampered with
  | Error _ -> ()
  | Ok agg' ->
      if Bindings.octez_lean_multisig_verify_aggregate_b pks agg' message slot
      then Alcotest.failf "tampered proof verified successfully") ;
  Lwt.return_unit
