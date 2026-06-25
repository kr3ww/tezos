(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    lib_zodal_node — gossip data model (Types)
   Invocation:   dune exec src/lib_zodal_node/test/main.exe
   Subject:      wire encodings round-trip and [Message_id.get_topic] maps each
                 message id to the topic it belongs to. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

let params = Cryptobox.Internal_for_tests.parameters ()

let t =
  match Cryptobox.make params with Ok t -> t | Error (`Fail _) -> assert false

(* A real proof-vector bundle and a real line, obtained from the encoder. *)
let proof_vectors, line =
  let state = Random.State.make [|1|] in
  let slot = Cryptobox.Internal_for_tests.generate_slot t ~state in
  match Cryptobox.encode t slot with
  | Error _ -> assert false
  | Ok (encoding, _pc, proof_vectors) -> (
      match Cryptobox.extract_line encoding ~kind:Cryptobox.Row ~index:0 with
      | Ok line -> (proof_vectors, line)
      | Error _ -> assert false)

let roundtrips enc equal v =
  let b = Data_encoding.Binary.to_bytes_exn enc v in
  let v' = Data_encoding.Binary.of_bytes_exn enc b in
  equal v v'

let check b msg = if not b then Alcotest.failf "%s" msg

let test_topic_roundtrip () =
  let topics =
    Types.Topic.
      [
        {slot_index = 0; topic_nb = Proof_vecs};
        {slot_index = 5; topic_nb = Line {kind = Cryptobox.Row; index = 3}};
        {slot_index = 7; topic_nb = Line {kind = Cryptobox.Col; index = 42}};
      ]
  in
  List.iter
    (fun topic ->
      check
        (roundtrips Types.Topic.encoding Types.Topic.equal topic)
        "topic encoding round-trip")
    topics

let test_message_id_roundtrip () =
  let mids =
    Types.Message_id.
      [
        {
          commitment = Cryptobox.Commitment.zero;
          level = 10l;
          slot_index = 2;
          content = Proof_vecs_id;
        };
        {
          commitment = Cryptobox.Commitment.zero;
          level = 11l;
          slot_index = 4;
          content = Line_id {kind = Cryptobox.Col; index = 9};
        };
      ]
  in
  List.iter
    (fun mid ->
      check
        (roundtrips Types.Message_id.encoding Types.Message_id.equal mid)
        "message_id encoding round-trip")
    mids

let test_message_roundtrip () =
  check
    (roundtrips
       Types.Message.encoding
       Types.Message.equal
       (Types.Message.Proof_vecs proof_vectors))
    "proof-vecs message round-trip" ;
  check
    (roundtrips
       Types.Message.encoding
       Types.Message.equal
       (Types.Message.Line line))
    "line message round-trip"

let test_attestable_event_roundtrip () =
  let to_bytes =
    Data_encoding.Binary.to_bytes_exn Types.Attestable_event.encoding
  in
  (* Encoding equality, so we need no structural equality on the event type. *)
  let equal a b = Bytes.equal (to_bytes a) (to_bytes b) in
  let events =
    Types.Attestable_event.
      [
        Attestable_slot
          {
            slot_id = {published_level = 9l; slot_index = 0};
            dimensions = {row = true; col = true};
          };
        Attestable_slot
          {
            slot_id = {published_level = 9l; slot_index = 2};
            dimensions = {row = true; col = false};
          };
        No_assignment {committee_level = 12l};
        Slot_has_trap {slot_id = {published_level = 3l; slot_index = 1}};
        Backfill
          {
            backfill_payload =
              {
                attestable_slots =
                  [
                    ( {published_level = 1l; slot_index = 0},
                      {row = true; col = false} );
                  ];
                trap_slot_ids = [];
                no_assignment_committee_levels = [4l; 5l];
              };
          };
      ]
  in
  List.iter
    (fun event ->
      check
        (roundtrips Types.Attestable_event.encoding equal event)
        "attestable_event encoding round-trip")
    events

let test_get_topic () =
  let line_mid =
    Types.Message_id.
      {
        commitment = Cryptobox.Commitment.zero;
        level = 1l;
        slot_index = 3;
        content = Line_id {kind = Cryptobox.Row; index = 7};
      }
  in
  check
    (Types.Topic.equal
       (Types.Message_id.get_topic line_mid)
       {slot_index = 3; topic_nb = Line {kind = Cryptobox.Row; index = 7}})
    "get_topic of a line id" ;
  let pv_mid = Types.Message_id.{line_mid with content = Proof_vecs_id} in
  check
    (Types.Topic.equal
       (Types.Message_id.get_topic pv_mid)
       {slot_index = 3; topic_nb = Proof_vecs})
    "get_topic of a proof-vecs id"

let () =
  Alcotest.run
    ~__FILE__
    "ZODA DAL node types"
    [
      ( "encodings",
        [
          Alcotest.test_case "topic round-trip" `Quick test_topic_roundtrip;
          Alcotest.test_case
            "message_id round-trip"
            `Quick
            test_message_id_roundtrip;
          Alcotest.test_case "message round-trip" `Quick test_message_roundtrip;
          Alcotest.test_case
            "attestable_event round-trip"
            `Quick
            test_attestable_event_roundtrip;
        ] );
      ("get_topic", [Alcotest.test_case "topic of id" `Quick test_get_topic]);
    ]
