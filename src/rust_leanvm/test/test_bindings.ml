(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Bindings = Octez_rust_leanvm

let xmss_secret_key_size = 40

let xmss_public_key_size = 32

let xmss_signature_size = 1212

let seed_size = 32

let message_size = 32

let generate_random_bytes size =
  Bytes.init size (fun _ -> char_of_int (Random.int 256))

let key_pair_equivalence name secret_key public_key secret_key_bytes
    public_key_bytes =
  Alcotest.(check bytes)
    (Printf.sprintf "secret key: %s equivalent to key_gen" name)
    (Bindings.octez_leanvm_secret_key_to_bytes secret_key)
    secret_key_bytes ;
  Alcotest.(check bytes)
    (Printf.sprintf "public key: %s equivalent to key_gen" name)
    (Bindings.octez_leanvm_public_key_to_bytes public_key)
    public_key_bytes

let test_key_gen () =
  let seed = generate_random_bytes seed_size in
  let slot_start = 0l in
  let slot_end = 31l in

  let secret_key, public_key =
    match Bindings.octez_leanvm_key_gen seed slot_start slot_end with
    | Ok pair -> pair
    | Error err -> Alcotest.failf "key_gen: generation failed: %s" err
  in

  (* Convert keys to bytes and verify sizes *)
  let secret_key_bytes = Bindings.octez_leanvm_secret_key_to_bytes secret_key in
  let public_key_bytes = Bindings.octez_leanvm_public_key_to_bytes public_key in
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
  (match Bindings.octez_leanvm_key_gen_opt seed slot_start slot_end with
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
    ( Bindings.octez_leanvm_secret_key_of_bytes secret_key_bytes,
      Bindings.octez_leanvm_public_key_of_bytes public_key_bytes )
  with
  | Ok _secret_key, Ok _public_key -> Lwt.return_unit
  | Error err, _ ->
      Alcotest.failf "Initialising secret key from bytes failed: %s" err
  | _, Error err ->
      Alcotest.failf "Initialising public key from bytes failed: %s" err

let test_sign () =
  let seed = generate_random_bytes seed_size in

  let secret_key, public_key =
    match Bindings.octez_leanvm_key_gen seed 0l 31l with
    | Ok pair -> pair
    | Error err -> Alcotest.failf "Key generation failed: %s" err
  in

  let message = generate_random_bytes message_size in
  let slot = 5l in

  match
    ( Bindings.octez_leanvm_sign secret_key message slot,
      Bindings.octez_leanvm_sign_opt secret_key message slot )
  with
  | Error err, _ -> Alcotest.failf "sign failed: %s" err
  | _, None -> Alcotest.failf "sign_opt failed"
  | Ok signature1, Some signature2 -> (
      let signature_bytes1 =
        Bindings.octez_leanvm_signature_to_bytes signature1
      in
      let signature_bytes2 =
        Bindings.octez_leanvm_signature_to_bytes signature2
      in

      (* Signing is deterministic, so sign and sign_opt yield the same
         signature; check that both verify under the same public key. *)
      Alcotest.(check bool)
        "sign signature verifies"
        true
        (Bindings.octez_leanvm_verify_b public_key message signature1) ;

      Alcotest.(check bool)
        "sign_opt signature verifies"
        true
        (Bindings.octez_leanvm_verify_b public_key message signature2) ;

      Alcotest.(check int)
        "sign signature size"
        xmss_signature_size
        (Bytes.length signature_bytes1) ;

      Alcotest.(check int)
        "sign_opt signature size"
        xmss_signature_size
        (Bytes.length signature_bytes2) ;

      match
        ( Bindings.octez_leanvm_signature_of_bytes signature_bytes1,
          Bindings.octez_leanvm_signature_of_bytes signature_bytes2 )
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
    match Bindings.octez_leanvm_key_gen seed 0l 31l with
    | Ok pair -> pair
    | Error err -> Alcotest.failf "Key generation failed: %s" err
  in

  let message = generate_random_bytes message_size in
  let slot = 5l in

  match Bindings.octez_leanvm_sign secret_key message slot with
  | Error err -> Alcotest.failf "Signing failed: %s" err
  | Ok signature -> (
      Alcotest.(check bool)
        "verify_b"
        true
        (Bindings.octez_leanvm_verify_b public_key message signature) ;
      match Bindings.octez_leanvm_verify public_key message signature with
      | Ok () -> Lwt.return_unit
      | Error err -> Alcotest.failf "Verification failed: %s" err)

let test_verify_invalid_signature () =
  let seed = generate_random_bytes seed_size in

  let secret_key, public_key =
    match Bindings.octez_leanvm_key_gen seed 0l 31l with
    | Ok pair -> pair
    | Error err -> Alcotest.failf "Key generation failed: %s" err
  in

  (* Sign two different messages *)
  let message1 = generate_random_bytes message_size in
  let message2 = generate_random_bytes message_size in
  let slot = 5l in

  match
    ( Bindings.octez_leanvm_sign secret_key message1 slot,
      Bindings.octez_leanvm_sign secret_key message2 slot )
  with
  | Error err, _ -> Alcotest.failf "Signing message1 failed: %s" err
  | _, Error err -> Alcotest.failf "Signing message2 failed: %s" err
  | Ok _signature1, Ok signature2 -> (
      (* Try to verify message1 with signature2 *)
      match Bindings.octez_leanvm_verify public_key message1 signature2 with
      | Ok () ->
          Alcotest.failf "Verification should have failed with wrong signature"
      | Error _ -> Lwt.return_unit)

(* Test that key_gen(_opt) and sign(_opt) reject negative slots (avoiding
   the silent i32 -> u32 reinterpretation). The slot is bound inside the
   signature, so verify does not take a slot argument. *)
let test_negative_slot () =
  let seed = generate_random_bytes seed_size in

  (* key_gen(_opt) rejects negative slot bounds *)
  if Bindings.octez_leanvm_key_gen seed (-1l) 31l |> Result.is_ok then
    Alcotest.failf "key_gen should have failed (negative slot_start)" ;
  if Bindings.octez_leanvm_key_gen seed 0l (-1l) |> Result.is_ok then
    Alcotest.failf "key_gen should have failed (negative slot_end)" ;
  if Bindings.octez_leanvm_key_gen_opt seed (-1l) 31l |> Option.is_some then
    Alcotest.failf "key_gen_opt should have failed (negative slot_start)" ;
  if Bindings.octez_leanvm_key_gen_opt seed 0l (-1l) |> Option.is_some then
    Alcotest.failf "key_gen_opt should have failed (negative slot_end)" ;

  let secret_key, _public_key =
    match Bindings.octez_leanvm_key_gen seed 0l 31l with
    | Ok pair -> pair
    | Error err -> Alcotest.failf "Key generation failed: %s" err
  in

  let message = generate_random_bytes message_size in

  (* sign(_opt) rejects negative slot *)
  if Bindings.octez_leanvm_sign secret_key message (-1l) |> Result.is_ok then
    Alcotest.failf "sign should have failed (negative slot)" ;
  if Bindings.octez_leanvm_sign_opt secret_key message (-1l) |> Option.is_some
  then Alcotest.failf "sign_opt should have failed (negative slot)" ;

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
  if Bindings.octez_leanvm_key_gen invalid_seed 0l 31l |> Result.is_ok then
    Alcotest.failf "key_gen should have failed (invalid seed size)" ;

  (* Test `key_gen_opt` with invalid seed size *)
  if Bindings.octez_leanvm_key_gen_opt invalid_seed 0l 31l |> Option.is_some
  then Alcotest.failf "key_gen_opt should have failed (invalid seed size)" ;

  let seed = generate_random_bytes seed_size in

  (* Test `key_gen` rejects slot_start > slot_end *)
  if Bindings.octez_leanvm_key_gen seed 31l 0l |> Result.is_ok then
    Alcotest.failf "key_gen should have failed (slot_start > slot_end)" ;

  (* Test `key_gen_opt` rejects slot_start > slot_end *)
  if Bindings.octez_leanvm_key_gen_opt seed 31l 0l |> Option.is_some then
    Alcotest.failf "key_gen_opt should have failed (slot_start > slot_end)" ;

  let secret_key, public_key =
    match Bindings.octez_leanvm_key_gen seed 0l 31l with
    | Ok pair -> pair
    | Error err -> Alcotest.failf "Key generation failed: %s" err
  in

  (* Test `sign` with invalid message size *)
  let invalid_message = generate_random_bytes (message_size + 1) in
  if Bindings.octez_leanvm_sign secret_key invalid_message 0l |> Result.is_ok
  then Alcotest.failf "sign should have failed (invalid message size)" ;

  (* Test `sign_opt` with invalid message size *)
  if
    Bindings.octez_leanvm_sign_opt secret_key invalid_message 0l
    |> Option.is_some
  then Alcotest.failf "sign_opt should have failed (invalid message size)" ;

  (* Test `verify` with invalid message size *)
  let message = generate_random_bytes message_size in
  let signature =
    match Bindings.octez_leanvm_sign secret_key message 0l with
    | Ok signature -> signature
    | Error err -> Alcotest.failf "Signing for test setup failed: %s" err
  in
  if
    Bindings.octez_leanvm_verify public_key invalid_message signature
    |> Result.is_ok
  then Alcotest.failf "verify should have failed (invalid message size)" ;

  let invalid_public_key_bytes =
    generate_random_bytes (xmss_public_key_size + 1)
  in

  (* Test `public_key_of_bytes` with invalid input buffer size *)
  if
    Bindings.octez_leanvm_public_key_of_bytes invalid_public_key_bytes
    |> Result.is_ok
  then
    Alcotest.failf "public_key_of_bytes should have failed (invalid input size)" ;

  (* Test `public_key_of_bytes_opt` with invalid input buffer size *)
  if
    Bindings.octez_leanvm_public_key_of_bytes_opt invalid_public_key_bytes
    |> Option.is_some
  then
    Alcotest.failf
      "public_key_of_bytes_opt should have failed (invalid input size)" ;

  let invalid_secret_key_bytes =
    generate_random_bytes (xmss_secret_key_size + 1)
  in

  (* Test `secret_key_of_bytes` with invalid input buffer size *)
  if
    Bindings.octez_leanvm_secret_key_of_bytes invalid_secret_key_bytes
    |> Result.is_ok
  then
    Alcotest.failf "secret_key_of_bytes should have failed (invalid input size)" ;

  (* Test `secret_key_of_bytes_opt` with invalid input buffer size *)
  if
    Bindings.octez_leanvm_secret_key_of_bytes_opt invalid_secret_key_bytes
    |> Option.is_some
  then
    Alcotest.failf
      "secret_key_of_bytes_opt should have failed (invalid input size)" ;

  (* Test `secret_key_of_bytes` rejects an embedded slot_start > slot_end *)
  let valid_secret_key_bytes =
    Bindings.octez_leanvm_secret_key_to_bytes secret_key
  in
  let bad_range = Bytes.copy valid_secret_key_bytes in
  Bytes.set_int32_le bad_range seed_size 31l ;
  Bytes.set_int32_le bad_range (seed_size + 4) 0l ;
  if Bindings.octez_leanvm_secret_key_of_bytes bad_range |> Result.is_ok then
    Alcotest.failf
      "secret_key_of_bytes should have failed (slot_start > slot_end)" ;
  if Bindings.octez_leanvm_secret_key_of_bytes_opt bad_range |> Option.is_some
  then
    Alcotest.failf
      "secret_key_of_bytes_opt should have failed (slot_start > slot_end)" ;

  let invalid_signature_bytes =
    generate_random_bytes (xmss_signature_size + 1)
  in

  (* Test `signature_of_bytes` with invalid input buffer size *)
  if
    Bindings.octez_leanvm_signature_of_bytes invalid_signature_bytes
    |> Result.is_ok
  then
    Alcotest.failf "signature_of_bytes should have failed (invalid input size)" ;

  (* Test `signature_of_bytes_opt` with invalid input buffer size *)
  if
    Bindings.octez_leanvm_signature_of_bytes_opt invalid_signature_bytes
    |> Option.is_some
  then
    Alcotest.failf
      "signature_of_bytes_opt should have failed (invalid input size)" ;

  Lwt.return_unit

(* SSZ is the plain concatenation of fixed-size fields, so every buffer of the
   right length decodes and there is no non-canonical range to reject: what
   used to be rejected at parse time (a base-P packing whose integer exceeded
   P^N) now simply fails to verify. Length is therefore the only parse-time
   check, and the round trip is what pins the layout. *)
let test_any_well_sized_buffer_decodes () =
  let pk_bytes = Bytes.make xmss_public_key_size '\xff' in
  (match Bindings.octez_leanvm_public_key_of_bytes pk_bytes with
  | Error err ->
      Alcotest.failf "public_key_of_bytes rejected a sized buffer: %s" err
  | Ok pk ->
      Alcotest.(check bytes)
        "public key round trips"
        pk_bytes
        (Bindings.octez_leanvm_public_key_to_bytes pk)) ;
  let sig_bytes = Bytes.make xmss_signature_size '\xff' in
  (match Bindings.octez_leanvm_signature_of_bytes sig_bytes with
  | Error err ->
      Alcotest.failf "signature_of_bytes rejected a sized buffer: %s" err
  | Ok s ->
      Alcotest.(check bytes)
        "signature round trips"
        sig_bytes
        (Bindings.octez_leanvm_signature_to_bytes s)) ;
  (* But such a key and signature are not a valid pair. *)
  (match
     ( Bindings.octez_leanvm_public_key_of_bytes_opt pk_bytes,
       Bindings.octez_leanvm_signature_of_bytes_opt sig_bytes )
   with
  | Some pk, Some signature ->
      Alcotest.(check bool)
        "an arbitrary buffer is not a valid signature"
        false
        (Bindings.octez_leanvm_verify_b
           pk
           (generate_random_bytes message_size)
           signature)
  | _ -> Alcotest.failf "a sized buffer failed to decode") ;
  Lwt.return_unit

(* === XMSS Aggregate Signature Scheme === *)

(* Build a fresh XMSS keypair valid for slots [slot, slot+1]. The slot
   range matches the upstream benchmark layout (one slot past `slot`), to
   keep the Merkle tree small and tests fast. *)
let make_signer ~slot =
  let seed = generate_random_bytes seed_size in
  match Bindings.octez_leanvm_key_gen seed slot (Int32.add slot 1l) with
  | Ok pair -> pair
  | Error err -> Alcotest.failf "Key generation failed: %s" err

(* Sign `message` at `slot` with `sk`. *)
let sign_msg ~slot sk message =
  match Bindings.octez_leanvm_sign sk message slot with
  | Ok sg -> sg
  | Error err -> Alcotest.failf "Signing failed: %s" err

(* Build a fresh (pk, msg, sig) triple signing `message` at `slot`,
   suitable for feeding into the aggregator as a `raw` entry. The
   message rides with each entry, since each signer signs its own
   message. *)
let make_raw_xmss ~slot ~message =
  let sk, pk = make_signer ~slot in
  (pk, message, sign_msg ~slot sk message)

(* Aggregate `raw` with no children. A proof carries the claims it covers, so
   it is re-fed to another aggregation as itself. *)
let aggregate_batch ~log_inv_rate raw =
  match Bindings.octez_leanvm_aggregate [] raw log_inv_rate with
  | Ok agg -> agg
  | Error err -> Alcotest.failf "aggregate failed: %s" err

let claims agg =
  Array.to_list (Bindings.octez_leanvm_aggregated_proof_claims agg)

(* Public keys are opaque custom blocks, so compare them through their bytes. *)
let key_bytes pk = Bindings.octez_leanvm_public_key_to_bytes pk

(* Round-trip: setup the prover, aggregate three fresh signatures (each
   at its own slot, each signing a distinct message) with no children,
   verify the aggregate, round-trip through bytes, and verify again. *)
let test_aggregate_round_trip () =
  Bindings.octez_leanvm_setup_prover () ;
  let log_inv_rate = 2 in
  let raw =
    [
      make_raw_xmss ~slot:3l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:5l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:7l ~message:(generate_random_bytes message_size);
    ]
  in
  let agg = aggregate_batch ~log_inv_rate raw in
  Alcotest.(check int)
    "aggregate claims three signers"
    3
    (List.length (claims agg)) ;
  Alcotest.(check bool)
    "verify_aggregate_b accepts valid aggregate"
    true
    (Bindings.octez_leanvm_verify_aggregate_b agg) ;
  (match Bindings.octez_leanvm_verify_aggregate agg with
  | Ok () -> ()
  | Error err -> Alcotest.failf "verify_aggregate failed: %s" err) ;
  let agg_bytes = Bindings.octez_leanvm_aggregated_proof_to_bytes agg in
  Alcotest.(check bool)
    "aggregated proof bytes are non-empty"
    true
    (Bytes.length agg_bytes > 0) ;
  let agg' =
    match Bindings.octez_leanvm_aggregated_proof_of_bytes agg_bytes with
    | Ok agg' -> agg'
    | Error err -> Alcotest.failf "aggregated_proof_of_bytes failed: %s" err
  in
  (match Bindings.octez_leanvm_verify_aggregate agg' with
  | Ok () -> ()
  | Error err ->
      Alcotest.failf "verify_aggregate after deserialise failed: %s" err) ;
  let as_bytes agg =
    List.map (fun (pk, msg) -> (key_bytes pk, msg)) (claims agg)
  in
  Alcotest.(check bool)
    "the round trip preserves the claims"
    true
    (as_bytes agg = as_bytes agg') ;
  Lwt.return_unit

(* Recursive aggregation, disjoint children: aggregate two non-overlapping
   batches into separate leaf proofs, then combine them as `children` of a
   new aggregation with no fresh `raw` entries. Exercises recursion over
   child proofs and the bytecode-claim sumcheck reduction. *)
let test_aggregate_recursive_disjoint () =
  Bindings.octez_leanvm_setup_prover () ;
  let log_inv_rate = 2 in
  let raw_a =
    [
      make_raw_xmss ~slot:3l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:5l ~message:(generate_random_bytes message_size);
    ]
  in
  let raw_b =
    [make_raw_xmss ~slot:9l ~message:(generate_random_bytes message_size)]
  in
  let agg_a = aggregate_batch ~log_inv_rate raw_a in
  let agg_b = aggregate_batch ~log_inv_rate raw_b in
  let agg_combined =
    match Bindings.octez_leanvm_aggregate [agg_a; agg_b] [] log_inv_rate with
    | Ok r -> r
    | Error err ->
        Alcotest.failf "recursive aggregate (disjoint) failed: %s" err
  in
  Alcotest.(check int)
    "disjoint recursive: claim count is the sum of the children's"
    3
    (List.length (claims agg_combined)) ;
  (match Bindings.octez_leanvm_verify_aggregate agg_combined with
  | Ok () -> ()
  | Error err -> Alcotest.failf "verify recursive (disjoint) failed: %s" err) ;
  Lwt.return_unit

(* Recursive aggregation with a child + fresh raw signatures merged in
   the final round. Production aggregation trees typically have this
   shape. *)
let test_aggregate_recursive_mixed () =
  Bindings.octez_leanvm_setup_prover () ;
  let log_inv_rate = 2 in
  let raw_child =
    [
      make_raw_xmss ~slot:2l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:5l ~message:(generate_random_bytes message_size);
    ]
  in
  let agg_child = aggregate_batch ~log_inv_rate raw_child in
  let raw_extra =
    [make_raw_xmss ~slot:11l ~message:(generate_random_bytes message_size)]
  in
  let agg_combined =
    match
      Bindings.octez_leanvm_aggregate [agg_child] raw_extra log_inv_rate
    with
    | Ok r -> r
    | Error err -> Alcotest.failf "recursive aggregate (mixed) failed: %s" err
  in
  Alcotest.(check int)
    "mixed recursive: claim count is child + raw"
    3
    (List.length (claims agg_combined)) ;
  (match Bindings.octez_leanvm_verify_aggregate agg_combined with
  | Ok () -> ()
  | Error err -> Alcotest.failf "verify recursive (mixed) failed: %s" err) ;
  Lwt.return_unit

(* Recursive aggregation, overlapping children: two children share a
   public key, reusing the same XMSS signature in both batches. XMSS is
   stateful, so signing twice with the same (secret key, slot) would be
   insecure; reusing one signature is both safe and the realistic shape
   of overlapping aggregation inputs. Exercises the claim deduplication
   of the merged signer set in upstream aggregation. *)
let test_aggregate_recursive_overlapping () =
  Bindings.octez_leanvm_setup_prover () ;
  let log_inv_rate = 2 in
  (* pk_a's (pubkey, message_a) claim appears in both children, so the
     (pubkey, message) dedup collapses the duplicate. pk_b and pk_c sign
     messages of their own. *)
  let message_a = generate_random_bytes message_size in
  let message_b = generate_random_bytes message_size in
  let message_c = generate_random_bytes message_size in
  let sk_a, pk_a = make_signer ~slot:5l in
  let sk_b, pk_b = make_signer ~slot:7l in
  let sk_c, pk_c = make_signer ~slot:9l in
  let sig_a = sign_msg ~slot:5l sk_a message_a in
  let raw_left =
    [
      (pk_a, message_a, sig_a);
      (pk_b, message_b, sign_msg ~slot:7l sk_b message_b);
    ]
  in
  let raw_right =
    [
      (pk_a, message_a, sig_a);
      (pk_c, message_c, sign_msg ~slot:9l sk_c message_c);
    ]
  in
  let agg_left = aggregate_batch ~log_inv_rate raw_left in
  let agg_right = aggregate_batch ~log_inv_rate raw_right in
  let agg_combined =
    match
      Bindings.octez_leanvm_aggregate [agg_left; agg_right] [] log_inv_rate
    with
    | Ok r -> r
    | Error err ->
        Alcotest.failf "recursive aggregate (overlapping) failed: %s" err
  in
  Alcotest.(check int)
    "overlapping recursive: the shared claim is counted once"
    3
    (List.length (claims agg_combined)) ;
  (match Bindings.octez_leanvm_verify_aggregate agg_combined with
  | Ok () -> ()
  | Error err -> Alcotest.failf "verify recursive (overlapping) failed: %s" err) ;
  Lwt.return_unit

(* Soundness: the claims a proof publishes are the pairs that were actually
   aggregated. Verification does not take a pair list, so this is what a
   caller compares its expectation against: a wrong message is caught because
   it is absent from the claims, not because verification was handed it. *)
let test_claims_report_the_aggregated_pairs () =
  Bindings.octez_leanvm_setup_prover () ;
  let log_inv_rate = 2 in
  let raw =
    [
      make_raw_xmss ~slot:3l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:7l ~message:(generate_random_bytes message_size);
    ]
  in
  let agg = aggregate_batch ~log_inv_rate raw in
  let claimed = claims agg in
  let expected =
    List.map (fun (pk, msg, _sig) -> (key_bytes pk, msg)) raw
    |> List.sort compare
  in
  let got = List.map (fun (pk, msg) -> (key_bytes pk, msg)) claimed in
  Alcotest.(check int) "one claim per signer" 2 (List.length got) ;
  Alcotest.(check bool)
    "the claims are exactly the aggregated pairs"
    true
    (List.sort compare got = expected) ;
  let wrong_message = generate_random_bytes message_size in
  Alcotest.(check bool)
    "a message nobody signed is absent from the claims"
    false
    (List.exists (fun (_, msg) -> Bytes.equal msg wrong_message) got) ;
  Lwt.return_unit

(* Soundness: proofs over disjoint signer sets publish disjoint claims, so a
   caller holding batch B's expectation cannot be satisfied by batch A's
   proof, however valid that proof is on its own. *)
let test_disjoint_aggregates_claim_disjoint_sets () =
  Bindings.octez_leanvm_setup_prover () ;
  let log_inv_rate = 2 in
  let raw_a =
    [
      make_raw_xmss ~slot:3l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:5l ~message:(generate_random_bytes message_size);
    ]
  in
  let raw_b =
    [
      make_raw_xmss ~slot:7l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:11l ~message:(generate_random_bytes message_size);
    ]
  in
  let agg_a = aggregate_batch ~log_inv_rate raw_a in
  let agg_b = aggregate_batch ~log_inv_rate raw_b in
  let keys agg = List.map (fun (pk, _) -> key_bytes pk) (claims agg) in
  Alcotest.(check bool)
    "each aggregate verifies on its own"
    true
    (Bindings.octez_leanvm_verify_aggregate_b agg_a
    && Bindings.octez_leanvm_verify_aggregate_b agg_b) ;
  Alcotest.(check bool)
    "their claims share no signer"
    false
    (List.exists
       (fun k -> List.mem ~equal:Bytes.equal k (keys agg_b))
       (keys agg_a)) ;
  Lwt.return_unit

(* Dedup invariant: aggregating a `raw` list with an exact duplicate
   `(pk, message)` entry must collapse it. Upstream sorts then
   `dedup_by` on the whole (key, message) pair. Reusing the same
   `XmssSignature` for the duplicate is safe (XMSS is stateful, so
   re-signing at the same slot would not be) and matches the upstream
   dedup contract. *)
let test_aggregate_intra_raw_dedup () =
  Bindings.octez_leanvm_setup_prover () ;
  let log_inv_rate = 2 in
  let message_a = generate_random_bytes message_size in
  let message_b = generate_random_bytes message_size in
  let message_c = generate_random_bytes message_size in
  let sk_a, pk_a = make_signer ~slot:5l in
  let sk_b, pk_b = make_signer ~slot:7l in
  let sk_c, pk_c = make_signer ~slot:9l in
  let sig_a = sign_msg ~slot:5l sk_a message_a in
  let sig_b = sign_msg ~slot:7l sk_b message_b in
  let sig_c = sign_msg ~slot:9l sk_c message_c in
  let raw =
    [
      (pk_a, message_a, sig_a);
      (pk_b, message_b, sig_b);
      (pk_c, message_c, sig_c);
      (pk_a, message_a, sig_a) (* duplicate of the first entry *);
    ]
  in
  let agg = aggregate_batch ~log_inv_rate raw in
  Alcotest.(check int)
    "duplicate (pk, message) deduped to 3 unique claims"
    3
    (List.length (claims agg)) ;
  Alcotest.(check bool)
    "deduped aggregate verifies"
    true
    (Bindings.octez_leanvm_verify_aggregate_b agg) ;
  Lwt.return_unit

(* The claims a proof publishes are in a canonical order that is reproducible
   from the bytes alone: sorted on the key's bytes, then the message's, with
   exact duplicates collapsed. This is the contract a verifier relies on to
   compare a proof's claims against an expectation it built itself, so it is
   pinned here rather than inferred from the aggregator's output order. *)
let test_claims_are_canonically_ordered () =
  Bindings.octez_leanvm_setup_prover () ;
  let log_inv_rate = 2 in
  let raw =
    [
      make_raw_xmss ~slot:3l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:5l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:9l ~message:(generate_random_bytes message_size);
    ]
  in
  let agg = aggregate_batch ~log_inv_rate raw in
  let as_bytes = List.map (fun (pk, msg) -> (key_bytes pk, msg)) (claims agg) in
  Alcotest.(check int) "three claims" 3 (List.length as_bytes) ;
  Alcotest.(check bool)
    "claims come back in byte order"
    true
    (as_bytes = List.sort compare as_bytes) ;
  Alcotest.(check bool)
    "no duplicates"
    true
    (List.length (List.sort_uniq compare as_bytes) = List.length as_bytes) ;
  Lwt.return_unit

(* `aggregate_opt` parallel surface: happy path returns Some and
   verifies; negative `log_inv_rate` and a bad message length each
   return None (mirroring the Result form's error paths). Both surfaces
   share `aggregate_inner`; this pins that the `_opt` wrapper maps every
   error to None. *)
let test_aggregate_opt_paths () =
  Bindings.octez_leanvm_setup_prover () ;
  let log_inv_rate = 2 in
  let raw =
    [
      make_raw_xmss ~slot:3l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:5l ~message:(generate_random_bytes message_size);
    ]
  in
  let agg =
    match Bindings.octez_leanvm_aggregate_opt [] raw log_inv_rate with
    | Some r -> r
    | None -> Alcotest.failf "aggregate_opt returned None on valid input"
  in
  Alcotest.(check bool)
    "aggregate_opt result verifies"
    true
    (Bindings.octez_leanvm_verify_aggregate_b agg) ;
  if Bindings.octez_leanvm_aggregate_opt [] raw (-1) |> Option.is_some then
    Alcotest.failf
      "aggregate_opt should have returned None (negative log_inv_rate)" ;
  let sk, pk = make_signer ~slot:7l in
  let message = generate_random_bytes message_size in
  let signature = sign_msg ~slot:7l sk message in
  let invalid_message = generate_random_bytes (message_size + 1) in
  if
    Bindings.octez_leanvm_aggregate_opt
      []
      [(pk, invalid_message, signature)]
      log_inv_rate
    |> Option.is_some
  then
    Alcotest.failf "aggregate_opt should have returned None (bad message size)" ;
  Lwt.return_unit

(* Empty-input contract: upstream reports aggregating zero signers with
   zero children as [AggregationError::Empty], which the FFI surfaces as
   `None` (and the Result form as `Err`). If upstream returns a degenerate
   `Some _`, this test fails so the contract gets pinned down explicitly.
   A panic is also mapped to `None`, so this test cannot tell the two
   apart. *)
let test_aggregate_empty_input () =
  Bindings.octez_leanvm_setup_prover () ;
  let log_inv_rate = 2 in
  match Bindings.octez_leanvm_aggregate_opt [] [] log_inv_rate with
  | None -> Lwt.return_unit
  | Some _ ->
      Alcotest.failf
        "aggregate_opt accepted empty input; pin down the produced shape \
         before treating this as acceptable"

(* Soundness against a modified expectation: a caller compares the claims a
   proof publishes against the set it expected, so truncating, extending or
   swapping a key in that expectation has to be detectable. Verification itself
   does not take the list, which is what removes the whole class of bugs
   where a caller passed a subset and counted phantom signers. *)
let test_claims_detect_a_modified_expectation () =
  Bindings.octez_leanvm_setup_prover () ;
  let log_inv_rate = 2 in
  let raw =
    [
      make_raw_xmss ~slot:3l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:5l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:7l ~message:(generate_random_bytes message_size);
    ]
  in
  let agg = aggregate_batch ~log_inv_rate raw in
  if not (Bindings.octez_leanvm_verify_aggregate_b agg) then
    Alcotest.failf "baseline aggregate failed to verify" ;
  let published =
    List.map (fun (pk, msg) -> (key_bytes pk, msg)) (claims agg)
  in
  Alcotest.(check int) "three signers expected" 3 (List.length published) ;
  let differs label modified =
    if published = List.sort compare modified then
      Alcotest.failf "a %s expectation matched the published claims" label
  in
  (match List.rev published with
  | [] -> Alcotest.failf "empty claims"
  | _last :: rest -> differs "truncated" (List.rev rest)) ;
  let extra_pk, extra_message, _extra_sig =
    make_raw_xmss ~slot:11l ~message:(generate_random_bytes message_size)
  in
  differs "extended" (published @ [(key_bytes extra_pk, extra_message)]) ;
  let _other_sk, other_pk = make_signer ~slot:13l in
  (match published with
  | (_pk, msg) :: rest ->
      differs "key-swapped" ((key_bytes other_pk, msg) :: rest)
  | [] -> Alcotest.failf "empty claims") ;
  Lwt.return_unit

(* Soundness: tampering with a serialised aggregate by flipping a byte
   must lead to rejection — either at deserialisation (bincode decoding
   fails) or at the subsequent `verify_aggregate`. *)
let test_aggregated_proof_tampered_bytes () =
  Bindings.octez_leanvm_setup_prover () ;
  let log_inv_rate = 2 in
  let raw =
    [
      make_raw_xmss ~slot:3l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:7l ~message:(generate_random_bytes message_size);
    ]
  in
  let agg = aggregate_batch ~log_inv_rate raw in
  let bytes = Bindings.octez_leanvm_aggregated_proof_to_bytes agg in
  let tampered = Bytes.copy bytes in
  let mid = Bytes.length tampered / 2 in
  Bytes.set_uint8 tampered mid (Bytes.get_uint8 tampered mid lxor 0xff) ;
  (match Bindings.octez_leanvm_aggregated_proof_of_bytes tampered with
  | Error _ -> ()
  | Ok agg' ->
      if Bindings.octez_leanvm_verify_aggregate_b agg' then
        Alcotest.failf "tampered proof verified successfully") ;
  Lwt.return_unit
