(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    lib_zodal_node — gossip message validation (ZODA step 8)
   Invocation:   dune exec src/lib_zodal_node/test/main.exe
   Subject:      [Message_validation.validate] accepts an honest line / proof
                 vector against the cached on-chain bundle and rejects every
                 mismatch (tampered cell, forged Merkle path, wrong coordinates,
                 wrong commitment, cross-slot bundle, kind/content disagreement);
                 returns [`Unknown] when the bundle is not cached yet, and admits
                 the identifier-only pre-check once it is. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

let params = Cryptobox.Internal_for_tests.parameters ()

let t =
  match Cryptobox.make params with Ok t -> t | Error (`Fail _) -> assert false

let random_slot ?(seed = 1) () =
  let state = Random.State.make [|seed|] in
  Cryptobox.Internal_for_tests.generate_slot t ~state

let encode_ok slot =
  match Cryptobox.encode t slot with Ok r -> r | Error _ -> assert false

let extract enc ~kind ~index =
  match Cryptobox.extract_line enc ~kind ~index with
  | Ok line -> line
  | Error (`Index_out_of_range s) -> Alcotest.failf "extract_line: %s" s

(* The (level, slot index) the messages under test are published at. *)
let level = 42l

let slot_index = 3

(* A bundle cache holding a single publication bundle at [(level, slot_index)]. *)
let publish pc =
  let p = Published_commitments.create () in
  Published_commitments.add p ~level ~slot_index pc ;
  p

let line_mid ~commitment ~kind ~index =
  Types.Message_id.
    {commitment; level; slot_index; content = Line_id {kind; index}}

let proof_vecs_mid ~commitment =
  Types.Message_id.{commitment; level; slot_index; content = Proof_vecs_id}

let verdict_str = function
  | `Valid -> "Valid"
  | `Invalid -> "Invalid"
  | `Unknown -> "Unknown"
  | `Outdated -> "Outdated"

let expect msg expected verdict =
  Alcotest.(check string) msg (verdict_str expected) (verdict_str verdict)

(* The row-root of a publication bundle. *)
let row_root (pc : Cryptobox.publication_commitment) = pc.Cryptobox.commitment

(* An honest row, with a matching identifier and the bundle cached, is valid. *)
let test_honest_line_valid () =
  let enc, pc, _pv = encode_ok (random_slot ()) in
  let line = extract enc ~kind:Cryptobox.Row ~index:0 in
  let published = publish pc in
  let message_id =
    line_mid ~commitment:(row_root pc) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "honest line is Valid"
    `Valid
    (Message_validation.validate
       t
       published
       ~message:(Types.Message.Line line)
       ~message_id
       ())

(* The identifier-only pre-check (no payload) must admit the message once its
   bundle is known — this is the gating fixed after the first step-8 wiring. *)
let test_id_only_bundle_known_valid () =
  let _enc, pc, _pv = encode_ok (random_slot ()) in
  let published = publish pc in
  let message_id =
    line_mid ~commitment:(row_root pc) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "id-only with known bundle is Valid"
    `Valid
    (Message_validation.validate t published ~message_id ())

(* No bundle cached for the publication: defer (so it is retried), do not reject. *)
let test_bundle_absent_unknown () =
  let enc, pc, _pv = encode_ok (random_slot ()) in
  let line = extract enc ~kind:Cryptobox.Row ~index:0 in
  let empty = Published_commitments.create () in
  let message_id =
    line_mid ~commitment:(row_root pc) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "absent bundle is Unknown"
    `Unknown
    (Message_validation.validate
       t
       empty
       ~message:(Types.Message.Line line)
       ~message_id
       ())

(* The identifier's commitment does not match the cached publication row-root. *)
let test_commitment_mismatch_invalid () =
  let enc_a, pc_a, _pv_a = encode_ok (random_slot ~seed:1 ()) in
  let _enc_b, pc_b, _pv_b = encode_ok (random_slot ~seed:2 ()) in
  let line = extract enc_a ~kind:Cryptobox.Row ~index:0 in
  let published = publish pc_a in
  (* Identifier announces slot B's row-root, but the cache holds slot A's. *)
  let message_id =
    line_mid ~commitment:(row_root pc_b) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "commitment mismatch is Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~message:(Types.Message.Line line)
       ~message_id
       ())

(* A corrupted cell makes the Merkle check fail. *)
let test_tampered_cell_invalid () =
  let enc, pc, _pv = encode_ok (random_slot ()) in
  let line = extract enc ~kind:Cryptobox.Row ~index:0 in
  let cells, path = Cryptobox.Internal_for_tests.line_parts line in
  let bad = Bytes.copy cells in
  Bytes.set bad 0 (Char.chr ((Char.code (Bytes.get bad 0) + 1) land 0xff)) ;
  let tampered =
    Cryptobox.Internal_for_tests.make_line
      Cryptobox.Row
      ~index:0
      ~cells:bad
      ~path
  in
  let published = publish pc in
  let message_id =
    line_mid ~commitment:(row_root pc) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "tampered cell is Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~message:(Types.Message.Line tampered)
       ~message_id
       ())

(* A forged Merkle path makes the inclusion check fail. *)
let test_forged_path_invalid () =
  let enc, pc, _pv = encode_ok (random_slot ()) in
  let line = extract enc ~kind:Cryptobox.Row ~index:0 in
  let cells, path = Cryptobox.Internal_for_tests.line_parts line in
  let bad_path = Bytes.copy path in
  if Bytes.length bad_path > 0 then
    Bytes.set bad_path 0 (Char.chr (Char.code (Bytes.get bad_path 0) lxor 0xff)) ;
  let tampered =
    Cryptobox.Internal_for_tests.make_line
      Cryptobox.Row
      ~index:0
      ~cells
      ~path:bad_path
  in
  let published = publish pc in
  let message_id =
    line_mid ~commitment:(row_root pc) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "forged path is Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~message:(Types.Message.Line tampered)
       ~message_id
       ())

(* The announced coordinates (kind/index) must match the carried line. *)
let test_wrong_coordinates_invalid () =
  let enc, pc, _pv = encode_ok (random_slot ()) in
  let line = extract enc ~kind:Cryptobox.Row ~index:0 in
  let published = publish pc in
  (* Same honest row 0, announced under the wrong index. *)
  let wrong_index =
    line_mid ~commitment:(row_root pc) ~kind:Cryptobox.Row ~index:1
  in
  expect
    "wrong index is Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~message:(Types.Message.Line line)
       ~message_id:wrong_index
       ()) ;
  (* ... and under the wrong kind. *)
  let wrong_kind =
    line_mid ~commitment:(row_root pc) ~kind:Cryptobox.Col ~index:0
  in
  expect
    "wrong kind is Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~message:(Types.Message.Line line)
       ~message_id:wrong_kind
       ())

(* An honest line whose identifier matches the cached bundle, but the cached
   bundle is another slot's: the Merkle check against the wrong roots fails. *)
let test_cross_slot_bundle_invalid () =
  let enc_a, _pc_a, _pv_a = encode_ok (random_slot ~seed:1 ()) in
  let _enc_b, pc_b, _pv_b = encode_ok (random_slot ~seed:2 ()) in
  let line_a = extract enc_a ~kind:Cryptobox.Row ~index:0 in
  let published = publish pc_b in
  let message_id =
    line_mid ~commitment:(row_root pc_b) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "line verified against another slot's bundle is Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~message:(Types.Message.Line line_a)
       ~message_id
       ())

(* Honest proof vectors hash to the on-chain proof digest. *)
let test_honest_proof_vecs_valid () =
  let _enc, pc, pv = encode_ok (random_slot ()) in
  let published = publish pc in
  let message_id = proof_vecs_mid ~commitment:(row_root pc) in
  expect
    "honest proof vectors are Valid"
    `Valid
    (Message_validation.validate
       t
       published
       ~message:(Types.Message.Proof_vecs pv)
       ~message_id
       ())

(* Proof vectors from another slot do not match the cached proof digest. *)
let test_wrong_proof_vecs_invalid () =
  let _enc_a, pc_a, _pv_a = encode_ok (random_slot ~seed:1 ()) in
  let _enc_b, _pc_b, pv_b = encode_ok (random_slot ~seed:2 ()) in
  let published = publish pc_a in
  let message_id = proof_vecs_mid ~commitment:(row_root pc_a) in
  expect
    "foreign proof vectors are Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~message:(Types.Message.Proof_vecs pv_b)
       ~message_id
       ())

(* The message kind must agree with its identifier's content. *)
let test_kind_content_mismatch_invalid () =
  let enc, pc, pv = encode_ok (random_slot ()) in
  let line = extract enc ~kind:Cryptobox.Row ~index:0 in
  let published = publish pc in
  (* A line carried under a proof-vectors identifier. *)
  let as_proof_vecs = proof_vecs_mid ~commitment:(row_root pc) in
  expect
    "line under a Proof_vecs id is Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~message:(Types.Message.Line line)
       ~message_id:as_proof_vecs
       ()) ;
  (* Proof vectors carried under a line identifier. *)
  let as_line =
    line_mid ~commitment:(row_root pc) ~kind:Cryptobox.Row ~index:0
  in
  expect
    "proof vectors under a Line id are Invalid"
    `Invalid
    (Message_validation.validate
       t
       published
       ~message:(Types.Message.Proof_vecs pv)
       ~message_id:as_line
       ())

let () =
  Alcotest.run
    ~__FILE__
    "ZODA DAL node message validation"
    [
      ( "message validation",
        [
          Alcotest.test_case "honest line is valid" `Quick test_honest_line_valid;
          Alcotest.test_case
            "id-only pre-check with known bundle"
            `Quick
            test_id_only_bundle_known_valid;
          Alcotest.test_case
            "absent bundle is unknown"
            `Quick
            test_bundle_absent_unknown;
          Alcotest.test_case
            "commitment mismatch is invalid"
            `Quick
            test_commitment_mismatch_invalid;
          Alcotest.test_case
            "tampered cell is invalid"
            `Quick
            test_tampered_cell_invalid;
          Alcotest.test_case
            "forged path is invalid"
            `Quick
            test_forged_path_invalid;
          Alcotest.test_case
            "wrong coordinates are invalid"
            `Quick
            test_wrong_coordinates_invalid;
          Alcotest.test_case
            "cross-slot bundle is invalid"
            `Quick
            test_cross_slot_bundle_invalid;
          Alcotest.test_case
            "honest proof vectors are valid"
            `Quick
            test_honest_proof_vecs_valid;
          Alcotest.test_case
            "wrong proof vectors are invalid"
            `Quick
            test_wrong_proof_vecs_invalid;
          Alcotest.test_case
            "kind/content mismatch is invalid"
            `Quick
            test_kind_content_mismatch_invalid;
        ] );
    ]
