(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

module Bindings = Octez_rust_lean_multisig

let xmss_secret_key_size = 28

let xmss_public_key_size = 31

let xmss_signature_size = 2329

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
        (Bindings.octez_lean_multisig_verify_b public_key message signature1) ;

      Alcotest.(check bool)
        "sign_opt signature verifies"
        true
        (Bindings.octez_lean_multisig_verify_b public_key message signature2) ;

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
        (Bindings.octez_lean_multisig_verify_b public_key message signature) ;
      match
        Bindings.octez_lean_multisig_verify public_key message signature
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
        Bindings.octez_lean_multisig_verify public_key message1 signature2
      with
      | Ok () ->
          Alcotest.failf "Verification should have failed with wrong signature"
      | Error _ -> Lwt.return_unit)

(* Test that key_gen(_opt) and sign(_opt) reject negative slots (avoiding
   the silent i32 -> u32 reinterpretation). The slot is bound inside the
   signature, so verify does not take a slot argument. *)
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

  let secret_key, _public_key =
    match Bindings.octez_lean_multisig_key_gen seed 0l 31l with
    | Ok pair -> pair
    | Error err -> Alcotest.failf "Key generation failed: %s" err
  in

  let message = generate_random_bytes message_size in

  (* sign(_opt) rejects negative slot *)
  if Bindings.octez_lean_multisig_sign secret_key message (-1l) |> Result.is_ok
  then Alcotest.failf "sign should have failed (negative slot)" ;
  if
    Bindings.octez_lean_multisig_sign_opt secret_key message (-1l)
    |> Option.is_some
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
    Bindings.octez_lean_multisig_verify public_key invalid_message signature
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
   and 2329-byte signatures (P^601 < 2^18631 < 2^18632). Without this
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

(* Build a fresh (pk, msg, sig) triple signing `message` at `slot`,
   suitable for feeding into the aggregator as a `raw` entry. The
   message rides with each entry now that the aggregator supports
   per-signer messages. *)
let make_raw_xmss ~slot ~message =
  let sk, pk = make_signer ~slot in
  (pk, message, sign_msg ~slot sk message)

(* Aggregate `raw` (with no children), returning the combined
   (pubkey, message) pairs list (sorted, deduplicated by upstream) and
   the aggregated proof. The pair list shape is what the FFI expects
   when re-feeding this result as a child of another aggregation. *)
let aggregate_batch ~log_inv_rate raw =
  match Bindings.octez_lean_multisig_aggregate [] raw log_inv_rate with
  | Ok (pairs, agg) -> (Array.to_list pairs, agg)
  | Error err -> Alcotest.failf "aggregate failed: %s" err

(* Round-trip: setup the prover, aggregate three fresh signatures (each
   at its own slot, each signing a distinct message) with no children,
   verify the aggregate, round-trip through bytes, and verify again. *)
let test_aggregate_round_trip () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let log_inv_rate = 2 in
  let raw =
    [
      make_raw_xmss ~slot:3l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:5l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:7l ~message:(generate_random_bytes message_size);
    ]
  in
  let pairs, agg =
    match Bindings.octez_lean_multisig_aggregate [] raw log_inv_rate with
    | Ok r -> r
    | Error err -> Alcotest.failf "aggregate failed: %s" err
  in
  Alcotest.(check int)
    "aggregate returns three combined pairs"
    3
    (Array.length pairs) ;
  let pairs_list = Array.to_list pairs in
  Alcotest.(check bool)
    "verify_aggregate_b accepts valid aggregate"
    true
    (Bindings.octez_lean_multisig_verify_aggregate_b pairs_list agg) ;
  (match Bindings.octez_lean_multisig_verify_aggregate pairs_list agg with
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
  (match Bindings.octez_lean_multisig_verify_aggregate pairs_list agg' with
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
  let pairs_a, agg_a = aggregate_batch ~log_inv_rate raw_a in
  let pairs_b, agg_b = aggregate_batch ~log_inv_rate raw_b in
  let children = [(pairs_a, agg_a); (pairs_b, agg_b)] in
  let pairs_combined, agg_combined =
    match Bindings.octez_lean_multisig_aggregate children [] log_inv_rate with
    | Ok r -> r
    | Error err ->
        Alcotest.failf "recursive aggregate (disjoint) failed: %s" err
  in
  Alcotest.(check int)
    "disjoint recursive: combined pair count is sum of children"
    3
    (Array.length pairs_combined) ;
  let pairs_combined_list = Array.to_list pairs_combined in
  (match
     Bindings.octez_lean_multisig_verify_aggregate
       pairs_combined_list
       agg_combined
   with
  | Ok () -> ()
  | Error err -> Alcotest.failf "verify recursive (disjoint) failed: %s" err) ;
  Lwt.return_unit

(* Recursive aggregation with a child + fresh raw signatures merged in
   the final round. Production aggregation trees typically have this
   shape. *)
let test_aggregate_recursive_mixed () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let log_inv_rate = 2 in
  let raw_child =
    [
      make_raw_xmss ~slot:2l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:5l ~message:(generate_random_bytes message_size);
    ]
  in
  let pairs_child, agg_child = aggregate_batch ~log_inv_rate raw_child in
  let raw_extra =
    [make_raw_xmss ~slot:11l ~message:(generate_random_bytes message_size)]
  in
  let pairs_combined, agg_combined =
    match
      Bindings.octez_lean_multisig_aggregate
        [(pairs_child, agg_child)]
        raw_extra
        log_inv_rate
    with
    | Ok r -> r
    | Error err -> Alcotest.failf "recursive aggregate (mixed) failed: %s" err
  in
  Alcotest.(check int)
    "mixed recursive: combined pair count is child + raw"
    3
    (Array.length pairs_combined) ;
  let pairs_combined_list = Array.to_list pairs_combined in
  (match
     Bindings.octez_lean_multisig_verify_aggregate
       pairs_combined_list
       agg_combined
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
  let log_inv_rate = 2 in
  (* All three signers share the same `message_a`; pk_a appears in both
     children with that message, so the (pubkey, message) dedup
     collapses the duplicate. The other two signers sign distinct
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
  let pairs_left, agg_left = aggregate_batch ~log_inv_rate raw_left in
  let pairs_right, agg_right = aggregate_batch ~log_inv_rate raw_right in
  let children = [(pairs_left, agg_left); (pairs_right, agg_right)] in
  let pairs_combined, agg_combined =
    match Bindings.octez_lean_multisig_aggregate children [] log_inv_rate with
    | Ok r -> r
    | Error err ->
        Alcotest.failf "recursive aggregate (overlapping) failed: %s" err
  in
  Alcotest.(check int)
    "overlapping recursive: combined pairs deduped to 3"
    3
    (Array.length pairs_combined) ;
  let pairs_combined_list = Array.to_list pairs_combined in
  (match
     Bindings.octez_lean_multisig_verify_aggregate
       pairs_combined_list
       agg_combined
   with
  | Ok () -> ()
  | Error err -> Alcotest.failf "verify recursive (overlapping) failed: %s" err) ;
  Lwt.return_unit

(* Soundness: a valid aggregate over a specific (pubkey, message) pair
   list must not verify if any one of the messages is replaced. *)
let test_verify_aggregate_wrong_message () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let log_inv_rate = 2 in
  let raw =
    [
      make_raw_xmss ~slot:3l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:7l ~message:(generate_random_bytes message_size);
    ]
  in
  let pairs, agg = aggregate_batch ~log_inv_rate raw in
  (* Mutate the first pair's message; the proof commits to the original
     message hash, so verification must reject. *)
  let wrong_message = generate_random_bytes message_size in
  let tampered =
    match pairs with
    | [] -> Alcotest.failf "empty pairs"
    | (pk, msg) :: rest ->
        if Bytes.equal wrong_message msg then
          Alcotest.failf "wrong_message accidentally equals original" ;
        (pk, wrong_message) :: rest
  in
  if Bindings.octez_lean_multisig_verify_aggregate_b tampered agg then
    Alcotest.failf "verify_aggregate_b accepted a wrong message" ;
  (match Bindings.octez_lean_multisig_verify_aggregate tampered agg with
  | Ok () -> Alcotest.failf "verify_aggregate accepted a wrong message"
  | Error _ -> ()) ;
  Lwt.return_unit

(* Soundness: a valid aggregate over one set of signers must not verify
   against an unrelated set of pairs. We aggregate two disjoint
   batches and cross-verify (proof from batch A, pairs from batch B). *)
let test_verify_aggregate_wrong_pubkeys () =
  Bindings.octez_lean_multisig_setup_prover () ;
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
  let _pairs_a, agg_a = aggregate_batch ~log_inv_rate raw_a in
  let pairs_b, _agg_b = aggregate_batch ~log_inv_rate raw_b in
  if Bindings.octez_lean_multisig_verify_aggregate_b pairs_b agg_a then
    Alcotest.failf "verify_aggregate_b accepted an unrelated pair set" ;
  (match Bindings.octez_lean_multisig_verify_aggregate pairs_b agg_a with
  | Ok () -> Alcotest.failf "verify_aggregate accepted an unrelated pair set"
  | Error _ -> ()) ;
  Lwt.return_unit

(* Dedup invariant: aggregating a `raw` list with an exact duplicate
   `(pk, message)` entry must collapse it. Upstream sorts then
   `dedup_by(merkle_root_eq && message_eq)`. Reusing the same
   `XmssSignature` for the duplicate is safe (XMSS is stateful, so
   re-signing at the same slot would not be) and matches the upstream
   dedup contract. *)
let test_aggregate_intra_raw_dedup () =
  Bindings.octez_lean_multisig_setup_prover () ;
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
  let pairs, agg = aggregate_batch ~log_inv_rate raw in
  Alcotest.(check int)
    "duplicate (pk, message) deduped to 3 unique pairs"
    3
    (List.length pairs) ;
  Alcotest.(check bool)
    "deduped aggregate verifies"
    true
    (Bindings.octez_lean_multisig_verify_aggregate_b pairs agg) ;
  Lwt.return_unit

(* Sortedness invariant on the verify side: upstream's
   `xmss_verify_aggregation` early-rejects with `InvalidProof` when
   `!pairs.is_sorted()`. The aggregator returns sorted pairs; reversing
   that list (n>=2 with distinct elements) is necessarily not sorted in
   upstream's order, regardless of how that order is defined. The FFI
   must surface this rejection. *)
let test_verify_aggregate_unsorted_pairs () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let log_inv_rate = 2 in
  let raw =
    [
      make_raw_xmss ~slot:3l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:5l ~message:(generate_random_bytes message_size);
    ]
  in
  let pairs, agg = aggregate_batch ~log_inv_rate raw in
  Alcotest.(check int) "two pairs to reverse" 2 (List.length pairs) ;
  let unsorted = List.rev pairs in
  if Bindings.octez_lean_multisig_verify_aggregate_b unsorted agg then
    Alcotest.failf "verify_aggregate_b accepted unsorted pairs" ;
  (match Bindings.octez_lean_multisig_verify_aggregate unsorted agg with
  | Ok () -> Alcotest.failf "verify_aggregate accepted unsorted pairs"
  | Error _ -> ()) ;
  Lwt.return_unit

(* `sort_pairs` reproduces the aggregator's canonical ordering: sorting the
   (pubkey, message) pairs the aggregator returned — handed back in reverse —
   yields exactly that same list, and the result then verifies even though
   the verifier rejects the un-sorted form. This is the contract verifiers
   rely on to reconstruct the order from bytes alone. *)
let test_sort_pairs_matches_aggregate () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let log_inv_rate = 2 in
  let raw =
    [
      make_raw_xmss ~slot:3l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:5l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:9l ~message:(generate_random_bytes message_size);
    ]
  in
  let pairs, agg = aggregate_batch ~log_inv_rate raw in
  let pk_msg_eq (pk_a, msg_a) (pk_b, msg_b) =
    Bytes.equal
      (Bindings.octez_lean_multisig_public_key_to_bytes pk_a)
      (Bindings.octez_lean_multisig_public_key_to_bytes pk_b)
    && Bytes.equal msg_a msg_b
  in
  let sorted =
    Array.to_list (Bindings.octez_lean_multisig_sort_pairs (List.rev pairs))
  in
  if not (List.equal pk_msg_eq sorted pairs) then
    Alcotest.failf "sort_pairs did not reproduce the canonical aggregate order" ;
  Alcotest.(check bool)
    "sorted pairs verify"
    true
    (Bindings.octez_lean_multisig_verify_aggregate_b sorted agg) ;
  Lwt.return_unit

(* `sort_pairs` collapses exact (pubkey, message) duplicates, matching the
   aggregator's `dedup`. *)
let test_sort_pairs_dedup () =
  let _sk, pk = make_signer ~slot:3l in
  let message = generate_random_bytes message_size in
  let deduped =
    Array.to_list
      (Bindings.octez_lean_multisig_sort_pairs
         [(pk, message); (pk, message); (pk, message)])
  in
  Alcotest.(check int)
    "duplicates collapsed to one pair"
    1
    (List.length deduped) ;
  Lwt.return_unit

(* Lowercase hex of a byte string, used to log/compare the bytecode hash
   without pulling in a `hex` dependency for this test target. *)
let to_hex b =
  String.concat
    ""
    (Stdlib.List.init (Bytes.length b) (fun i ->
         Printf.sprintf "%02x" (Char.code (Bytes.get b i))))

(* The verifier folds the compiled bytecode's hash into its Fiat–Shamir
   transcript, so the hash is part of what makes a proof verify. It must be a
   fixed value: stable across repeated calls, and identical whether the prover
   or only the verifier was set up. The cross-process and cross-architecture
   dimensions this test cannot prove alone are covered by running the binary
   repeatedly / on arm64 — Rust reseeds its `HashMap` per process, so any
   dependence of bytecode compilation on hash-map iteration order surfaces as
   a mismatch between separate process invocations. *)
let test_bytecode_hash_stable () =
  Bindings.octez_lean_multisig_setup_verifier () ;
  let h1 = Bindings.octez_lean_multisig_bytecode_hash () in
  let h2 = Bindings.octez_lean_multisig_bytecode_hash () in
  Bindings.octez_lean_multisig_setup_prover () ;
  let h3 = Bindings.octez_lean_multisig_bytecode_hash () in
  Alcotest.(check int) "hash is 32 bytes" 32 (Bytes.length h1) ;
  Alcotest.(check bool)
    "hash is not degenerate (all-zero)"
    false
    (Bytes.equal h1 (Bytes.make 32 '\000')) ;
  Alcotest.(check bool) "hash stable across calls" true (Bytes.equal h1 h2) ;
  Alcotest.(check bool)
    "hash stable after prover setup"
    true
    (Bytes.equal h1 h3) ;
  (* Logged so the cross-arch golden can be captured from a reference run:
     `dune exec src/rust_lean_multisig/test/main.exe 2>&1 | grep bytecode-hash`. *)
  Format.eprintf "bytecode-hash = %s@." (to_hex h1) ;
  Lwt.return_unit

(* Pin the bytecode hash to a value captured on a reference architecture. Any
   drift — a vendored-crate bump, a compiler change, an arch difference —
   flips this and forces a conscious re-pin. Run on arm64 as well as x86_64
   and confirm both match this constant. *)
let expected_bytecode_hash =
  (* Captured on x86_64; confirmed identical across separate process
     invocations. Re-pin (and confirm on arm64) if the vendored leanMultisig
     crate or the bytecode compiler changes. *)
  "664b792241a2ef40a395386106d4fa08d5c4d760cd1ad35f977810404568ee2d"

let test_bytecode_hash_matches_golden () =
  Bindings.octez_lean_multisig_setup_verifier () ;
  let actual = to_hex (Bindings.octez_lean_multisig_bytecode_hash ()) in
  Alcotest.(check string)
    "bytecode hash matches committed golden"
    expected_bytecode_hash
    actual ;
  Lwt.return_unit

(* `aggregate_opt` parallel surface: happy path returns Some and
   verifies; negative `log_inv_rate` and a bad message length each
   return None (mirroring the Result form's error paths). Catches drift
   between the two surfaces, which currently duplicate their decoding
   glue. *)
let test_aggregate_opt_paths () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let log_inv_rate = 2 in
  let raw =
    [
      make_raw_xmss ~slot:3l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:5l ~message:(generate_random_bytes message_size);
    ]
  in
  let pairs, agg =
    match Bindings.octez_lean_multisig_aggregate_opt [] raw log_inv_rate with
    | Some r -> r
    | None -> Alcotest.failf "aggregate_opt returned None on valid input"
  in
  Alcotest.(check bool)
    "aggregate_opt result verifies"
    true
    (Bindings.octez_lean_multisig_verify_aggregate_b (Array.to_list pairs) agg) ;
  if Bindings.octez_lean_multisig_aggregate_opt [] raw (-1) |> Option.is_some
  then
    Alcotest.failf
      "aggregate_opt should have returned None (negative log_inv_rate)" ;
  let sk, pk = make_signer ~slot:7l in
  let message = generate_random_bytes message_size in
  let signature = sign_msg ~slot:7l sk message in
  let invalid_message = generate_random_bytes (message_size + 1) in
  if
    Bindings.octez_lean_multisig_aggregate_opt
      []
      [(pk, invalid_message, signature)]
      log_inv_rate
    |> Option.is_some
  then
    Alcotest.failf "aggregate_opt should have returned None (bad message size)" ;
  Lwt.return_unit

(* Empty-input contract: aggregating zero signers with zero children
   has no documented behaviour upstream. Expected here: the FFI
   surfaces the empty input as `None` (and the Result form as `Err`).
   If upstream returns a degenerate `Some _`, this test fails so the
   contract gets pinned down explicitly. A panic would also fail the
   test, which is the right outcome. *)
let test_aggregate_empty_input () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let log_inv_rate = 2 in
  match Bindings.octez_lean_multisig_aggregate_opt [] [] log_inv_rate with
  | None -> Lwt.return_unit
  | Some _ ->
      Alcotest.failf
        "aggregate_opt accepted empty input; pin down the produced shape \
         before treating this as acceptable"

(* Soundness against pair-list modifications: a valid aggregate must
   reject verification against any structurally modified pair list.
   Tested shapes: truncation (drop last), extension (append fresh
   signer), and single-pubkey swap (keep msg, replace pk). The
   rejection cause may be sortedness or content — both are acceptable
   evidence; the OCaml side cannot independently sort by upstream's
   internal `[F; 8]` order. *)
let test_verify_aggregate_pair_list_modifications () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let log_inv_rate = 2 in
  let raw =
    [
      make_raw_xmss ~slot:3l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:5l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:7l ~message:(generate_random_bytes message_size);
    ]
  in
  let pairs, agg = aggregate_batch ~log_inv_rate raw in
  Alcotest.(check int) "three signers expected" 3 (List.length pairs) ;
  if not (Bindings.octez_lean_multisig_verify_aggregate_b pairs agg) then
    Alcotest.failf "baseline aggregate failed to verify" ;
  let must_reject label modified =
    if Bindings.octez_lean_multisig_verify_aggregate_b modified agg then
      Alcotest.failf "verify_aggregate_b accepted %s" label ;
    match Bindings.octez_lean_multisig_verify_aggregate modified agg with
    | Ok () -> Alcotest.failf "verify_aggregate accepted %s" label
    | Error _ -> ()
  in
  let truncated =
    match List.rev pairs with
    | [] -> Alcotest.failf "empty pairs"
    | _last :: rest -> List.rev rest
  in
  must_reject "truncated pair list" truncated ;
  let extra_pk, extra_message, _extra_sig =
    make_raw_xmss ~slot:11l ~message:(generate_random_bytes message_size)
  in
  must_reject "extended pair list" (pairs @ [(extra_pk, extra_message)]) ;
  let _other_sk, other_pk = make_signer ~slot:13l in
  let swapped =
    match pairs with
    | (_pk, msg) :: rest -> (other_pk, msg) :: rest
    | [] -> Alcotest.failf "empty pairs"
  in
  must_reject "single-pubkey swap" swapped ;
  Lwt.return_unit

(* Soundness: tampering with a serialised aggregate by flipping a byte
   must lead to rejection — either at deserialisation (postcard/lz4
   detects corruption) or at the subsequent `verify_aggregate`. *)
let test_aggregated_proof_tampered_bytes () =
  Bindings.octez_lean_multisig_setup_prover () ;
  let log_inv_rate = 2 in
  let raw =
    [
      make_raw_xmss ~slot:3l ~message:(generate_random_bytes message_size);
      make_raw_xmss ~slot:7l ~message:(generate_random_bytes message_size);
    ]
  in
  let pairs, agg = aggregate_batch ~log_inv_rate raw in
  let bytes = Bindings.octez_lean_multisig_aggregated_proof_to_bytes agg in
  let tampered = Bytes.copy bytes in
  let mid = Bytes.length tampered / 2 in
  Bytes.set_uint8 tampered mid (Bytes.get_uint8 tampered mid lxor 0xff) ;
  (match Bindings.octez_lean_multisig_aggregated_proof_of_bytes tampered with
  | Error _ -> ()
  | Ok agg' ->
      if Bindings.octez_lean_multisig_verify_aggregate_b pairs agg' then
        Alcotest.failf "tampered proof verified successfully") ;
  Lwt.return_unit
