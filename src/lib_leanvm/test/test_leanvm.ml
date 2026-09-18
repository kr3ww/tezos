(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Leanvm
    Invocation:   dune exec src/lib_leanvm/test/main.exe
    Subject:      Smoke test for the OCaml wrapper: a single XMSS round
                  trip through {!Leanvm.generate_key_pair},
                  {!Leanvm.sign}, and {!Leanvm.verify_b}; and an invalid
                  signature failing aggregation without wedging the
                  prover. *)

let test_xmss_round_trip () =
  let seed = Bytes.make Leanvm.seed_size 'a' in
  let sk, pk =
    match Leanvm.generate_key_pair_opt ~seed ~slot_start:0l ~slot_end:31l with
    | Some pair -> pair
    | None -> Alcotest.failf "generate_key_pair_opt failed"
  in
  let message = Bytes.make Leanvm.message_size 'm' in
  let signature =
    match Leanvm.sign_opt ~slot:7l sk message with
    | Some s -> s
    | None -> Alcotest.failf "sign_opt failed"
  in
  Alcotest.(check bool)
    "valid signature verifies"
    true
    (Leanvm.verify_b pk message signature)

(* A raw signature that decodes but does not verify fails while proving,
   when the guest checks it. That failure must come back as an [Error], and
   leave the prover usable: the runtime lock reacquired and the proving
   mutex released, so a later valid aggregation still runs. *)
let test_aggregate_invalid_signature_is_an_error () =
  let seed = Bytes.make Leanvm.seed_size 'b' in
  let sk, pk =
    match Leanvm.generate_key_pair_opt ~seed ~slot_start:0l ~slot_end:7l with
    | Some pair -> pair
    | None -> Alcotest.failf "generate_key_pair_opt failed"
  in
  let message = Bytes.make Leanvm.message_size 'm' in
  let signature =
    match Leanvm.sign ~slot:3l sk message with
    | Ok s -> s
    | Error e -> Alcotest.failf "sign failed: %s" e
  in
  (* Flip the low bit of the first WOTS chain tip. The encoding, which only
     depends on the randomness, still decodes, so the bad signature reaches
     the prover instead of being rejected up front. *)
  let tampered =
    let bytes = Leanvm.signature_to_bytes signature in
    Bytes.set_uint8 bytes 0 (Bytes.get_uint8 bytes 0 lxor 1) ;
    match Leanvm.signature_from_bytes bytes with
    | Ok s -> s
    | Error e -> Alcotest.failf "tampered signature does not decode: %s" e
  in
  Alcotest.(check bool)
    "the tampered signature does not verify"
    false
    (Leanvm.verify_b pk message tampered) ;
  Leanvm.setup_prover () ;
  let aggregate signature =
    Leanvm.aggregate
      ~children:[]
      ~raw:[(pk, message, signature)]
      ~log_inv_rate:2
  in
  (match aggregate tampered with
  | Ok _ -> Alcotest.failf "aggregating an invalid signature succeeded"
  | Error _ -> ()) ;
  match aggregate signature with
  | Error e ->
      Alcotest.failf "valid aggregation after a failed one failed: %s" e
  | Ok proof ->
      Alcotest.(check bool)
        "the aggregate verifies"
        true
        (Leanvm.verify_aggregate_b proof)

let tests =
  [
    ("xmss_round_trip", `Quick, test_xmss_round_trip);
    ( "aggregate_invalid_signature_is_an_error",
      `Slow,
      test_aggregate_invalid_signature_is_an_error );
  ]

let () = Alcotest.run ~__FILE__ "leanvm" [("wrapper", tests)]
