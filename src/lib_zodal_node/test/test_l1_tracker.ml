(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    lib_zodal_node — L1 tracker (accuser input, HLP step 12, 5a)
   Invocation:   dune exec src/lib_zodal_node/test/main.exe
   Subject:      the raw-JSON parsers that turn a block's consensus operations
                 and its [attestation_rights] into the per-delegate DAL
                 attestation view the trap accuser consumes. Guards against
                 drift in the on-chain attestation / attestation-rights JSON
                 shapes (the decoupled node never links proto_alpha). *)

let json_of_string s =
  match Data_encoding.Json.from_string s with
  | Ok j -> j
  | Error e -> Alcotest.failf "invalid test JSON: %s" e

(* A standalone [attestation_with_dal] operation yields exactly one entry: its
   Tenderbake [slot] and the raw [dal_attestation] bitset string. *)
let test_standalone_attestation () =
  let op =
    json_of_string
      {|{ "branch": "b",
          "contents": [
            { "kind": "attestation_with_dal", "level": 1331,
              "block_payload_hash": "h", "dal_attestation": "2048",
              "round": 0, "slot": 5 } ],
          "signature": "sig" }|}
  in
  match L1_tracker.attesters_of_operation op with
  | [(tb_slot, dal_attestation, _op)] ->
      Alcotest.(check int) "tb_slot" 5 tb_slot ;
      Alcotest.(check (option string))
        "dal bitset"
        (Some "2048")
        dal_attestation
  | l -> Alcotest.failf "expected 1 attester, got %d" (List.length l)

(* A plain [attestation] (no DAL) still yields an entry, with no bitset. *)
let test_standalone_attestation_no_dal () =
  let op =
    json_of_string
      {|{ "contents": [
            { "kind": "attestation", "level": 1331, "round": 0, "slot": 7 } ] }|}
  in
  match L1_tracker.attesters_of_operation op with
  | [(tb_slot, dal_attestation, _)] ->
      Alcotest.(check int) "tb_slot" 7 tb_slot ;
      Alcotest.(check (option string)) "no bitset" None dal_attestation
  | l -> Alcotest.failf "expected 1 attester, got %d" (List.length l)

(* An [attestations_aggregate] yields one entry per committee member, carrying
   each member's [slot] and optional [dal_attestation]. *)
let test_aggregate_attestation () =
  let op =
    json_of_string
      {|{ "contents": [
            { "kind": "attestations_aggregate",
              "consensus_content": { "level": 1331, "round": 0,
                                     "block_payload_hash": "h" },
              "committee": [
                { "slot": 0 },
                { "slot": 23, "dal_attestation": "2048" },
                { "slot": 51, "dal_attestation": "0" } ] } ] }|}
  in
  let entries = L1_tracker.attesters_of_operation op in
  Alcotest.(check int) "3 committee members" 3 (List.length entries) ;
  let slot_and_dal =
    List.map (fun (tb_slot, dal, _) -> (tb_slot, dal)) entries
  in
  Alcotest.(check (list (pair int (option string))))
    "per-member slot and bitset"
    [(0, None); (23, Some "2048"); (51, Some "0")]
    slot_and_dal

(* Preattestations and other kinds are ignored. *)
let test_non_attestation_ignored () =
  let op =
    json_of_string
      {|{ "contents": [ { "kind": "preattestation", "slot": 3 } ] }|}
  in
  Alcotest.(check int)
    "no entries"
    0
    (List.length (L1_tracker.attesters_of_operation op))

(* [attestation_rights] JSON maps a delegate's [first_slot] to its pkh; an
   attestation's [slot] equals some delegate's [first_slot], so this is the
   tb_slot -> delegate lookup the accuser needs. *)
let test_first_slot_to_delegate () =
  let pkh = Signature.Public_key_hash.zero in
  let pkh_b58 = Signature.Public_key_hash.to_b58check pkh in
  let rights =
    json_of_string
      (Printf.sprintf
         {|[ { "level": 1330,
               "delegates": [
                 { "delegate": %S, "first_slot": 5,
                   "attesting_power": 10, "consensus_key": %S } ] } ]|}
         pkh_b58
         pkh_b58)
  in
  let map = L1_tracker.first_slot_to_delegate_of_json rights in
  Alcotest.(check bool)
    "first_slot 5 -> delegate"
    true
    (match L1_tracker.Tb_slot_map.find 5 map with
    | Some d -> Signature.Public_key_hash.equal d pkh
    | None -> false) ;
  Alcotest.(check bool)
    "absent slot -> none"
    true
    (Option.is_none (L1_tracker.Tb_slot_map.find 99 map))

let () =
  Alcotest.run
    ~__FILE__
    "zodal-node"
    [
      ( "l1_tracker (accuser input)",
        [
          Alcotest.test_case
            "standalone attestation_with_dal"
            `Quick
            test_standalone_attestation;
          Alcotest.test_case
            "standalone attestation without dal"
            `Quick
            test_standalone_attestation_no_dal;
          Alcotest.test_case
            "attestations_aggregate"
            `Quick
            test_aggregate_attestation;
          Alcotest.test_case
            "non-attestation ignored"
            `Quick
            test_non_attestation_ignored;
          Alcotest.test_case
            "first_slot -> delegate"
            `Quick
            test_first_slot_to_delegate;
        ] );
    ]
