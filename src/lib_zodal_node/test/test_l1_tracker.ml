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

(* ── DAL attestation bitset decoder ──────────────────────────────────────────

   Hand-computed vectors that pin the chunked layout of proto_alpha's
   [Dal_attestations_repr] (header of [number_of_lags] bits, then per non-empty
   lag: chunks of [1 is_last bit + 7 data bits]; slot [s]'s row/column bits at
   data indices [2*s] / [2*s+1]). The e2e tezt is the authoritative drift guard;
   these catch a regression fast. *)

module Bitset = Dal_attestation_bitset

let z s = Z.of_string s

(* number_of_slots = 4 (8 data bits, up to 2 chunks), number_of_lags = 2. Lag 0
   attests (Row, slot 0) only, lag 1 is empty. Header bit 0 set; chunk 0 at
   offset 2 with is_last bit (bit 2) and the row bit of slot 0 (data index 0 ->
   bit 3). So z = 1 + 4 + 8 = 13. *)
let test_decode_single_chunk () =
  let z = z "13" in
  let attested ~lag_index ~dimension slot =
    Bitset.is_attested
      z
      ~number_of_slots:4
      ~number_of_lags:2
      ~lag_index
      ~dimension
      slot
  in
  Alcotest.(check bool)
    "lag0 row slot0 attested"
    true
    (attested ~lag_index:0 ~dimension:Bitset.Row 0) ;
  Alcotest.(check bool)
    "lag0 col slot0 not attested"
    false
    (attested ~lag_index:0 ~dimension:Bitset.Col 0) ;
  Alcotest.(check bool)
    "empty lag1 not attested"
    false
    (attested ~lag_index:1 ~dimension:Bitset.Row 0)

(* Same geometry; lag 0 attests (Col, slot 3), whose data index is 7 — in the
   second chunk. Header bit 0; chunk 0 not last (bit 2 clear); chunk 1 is_last
   (bit 10) with the bit at data_bit_position = 2 + 1*8 + 1 = 11. z = 1 + 1024 +
   2048 = 3073. *)
let test_decode_multi_chunk () =
  let z = z "3073" in
  let attested ~dimension slot =
    Bitset.is_attested
      z
      ~number_of_slots:4
      ~number_of_lags:2
      ~lag_index:0
      ~dimension
      slot
  in
  Alcotest.(check bool)
    "lag0 col slot3 attested (2nd chunk)"
    true
    (attested ~dimension:Bitset.Col 3) ;
  Alcotest.(check bool)
    "lag0 row slot3 not attested"
    false
    (attested ~dimension:Bitset.Row 3)

(* Out-of-range indices and empty bitset decode to [false], never raise. *)
let test_decode_out_of_range () =
  let attested z ~lag_index ~dimension slot =
    Bitset.is_attested
      z
      ~number_of_slots:4
      ~number_of_lags:2
      ~lag_index
      ~dimension
      slot
  in
  Alcotest.(check bool)
    "empty bitset"
    false
    (attested (z "0") ~lag_index:0 ~dimension:Bitset.Row 0) ;
  Alcotest.(check bool)
    "slot out of range"
    false
    (attested (z "13") ~lag_index:0 ~dimension:Bitset.Row 99) ;
  Alcotest.(check bool)
    "lag out of range"
    false
    (attested (z "13") ~lag_index:5 ~dimension:Bitset.Row 0)

(* ── Accuser candidate enumeration (part 5b) ─────────────────────────────────

   End-to-end over the pure pieces: a delegate that DAL-attested a dimension
   (bitset [z]) and is assigned a line the node holds becomes a candidate iff
   that line is a trap for it. [traps_fraction = 1] makes every held assigned
   line a trap; [0] makes none — so the enumeration is exercised deterministically
   without brute-forcing a real trap draw. *)

module Cryptobox = Tezos_crypto_zodal.Cryptobox

let t =
  match Cryptobox.make (Cryptobox.Internal_for_tests.parameters ()) with
  | Ok t -> t
  | Error (`Fail _) -> assert false

let encoding, pc, _pv =
  let state = Random.State.make [|1|] in
  let slot = Cryptobox.Internal_for_tests.generate_slot t ~state in
  match Cryptobox.encode t slot with Ok r -> r | Error _ -> assert false

let extract ~kind ~index =
  match Cryptobox.extract_line encoding ~kind ~index with
  | Ok line -> line
  | Error (`Index_out_of_range s) -> Alcotest.failf "extract_line: %s" s

(* slot_index 0 so the "13" bitset (lag 0, Row, slot 0) attests it. *)
let slot_id : Store.slot_id = {published_level = 7l; slot_index = 0}

let delegate =
  Signature.Public_key_hash.of_b58check_exn
    "tz1irJKkXS2DBWkU1NnmFQx1c1L7pbGg4yhk"

let with_temp_store f =
  let root_dir = Filename.temp_file "zodal_accuser" "" in
  Sys.remove root_dir ;
  Fun.protect
    ~finally:(fun () ->
      try Lwt_main.run (Lwt_utils_unix.remove_dir root_dir) with _ -> ())
    (fun () -> Lwt_main.run (f root_dir))

let ok = function
  | Ok x -> x
  | Error err -> Alcotest.failf "%a" Error_monad.pp_print_trace err

let run_candidates ~traps_fraction =
  with_temp_store (fun root_dir ->
      let open Lwt_result_syntax in
      let* store = Store.init ~root_dir in
      (* The node holds the delegate's assigned row line (index 0). *)
      let* () =
        Store.save store slot_id (extract ~kind:Cryptobox.Row ~index:0)
      in
      let attester =
        L1_tracker.
          {
            delegate;
            tb_slot = 0;
            dal_attestation = Some "13";
            attestation_op = `Null;
          }
      in
      let line_assignment = L1_tracker.[{delegate; topics = [0]}] in
      Accuser.candidates
        store
        ~slot_id
        ~commitment:pc.Cryptobox.commitment
        ~lag_index:0
        ~number_of_slots:4
        ~number_of_lags:2
        ~traps_fraction
        ~line_assignment
        ~attesters:[attester])
  |> ok

(* A held, assigned line of a vouched dimension that is a trap yields exactly one
   candidate against the attesting delegate. *)
let test_candidate_produced () =
  let candidates = run_candidates ~traps_fraction:Q.one in
  match candidates with
  | [c] ->
      Alcotest.(check bool)
        "candidate delegate"
        true
        (Signature.Public_key_hash.equal c.Accuser.delegate delegate) ;
      Alcotest.(check int) "candidate slot" 0 c.Accuser.slot_index ;
      Alcotest.(check bool)
        "candidate line is the held row line"
        true
        (match Cryptobox.line_kind c.Accuser.line with
        | Cryptobox.Row -> Compare.Int.(Cryptobox.line_index c.Accuser.line = 0)
        | Cryptobox.Col -> false)
  | l -> Alcotest.failf "expected 1 candidate, got %d" (List.length l)

(* No trap (fraction 0) -> no denunciation, even though the line is held and
   assigned and the dimension was vouched. *)
let test_no_candidate_when_not_trap () =
  Alcotest.(check int)
    "no candidate"
    0
    (List.length (run_candidates ~traps_fraction:Q.zero))

(* The forge JSON embeds the observed attestation in the *inlined* form
   ([operations], a single content — not [contents]), keeps its branch and
   signature, and carries the ZODA [line]. This pins the shape the L1
   forge/operations RPC (hence the protocol operation encoding) expects. *)
let test_build_entrapment_json () =
  let attestation_op =
    json_of_string
      {|{ "branch": "BLbranch",
          "contents": [
            { "kind": "attestation_with_dal", "level": 1331,
              "block_payload_hash": "h", "dal_attestation": "13",
              "round": 0, "slot": 5 } ],
          "signature": "sigABC" }|}
  in
  let candidate =
    Accuser.
      {
        delegate;
        published_level = 7l;
        slot_index = 0;
        line = extract ~kind:Cryptobox.Row ~index:0;
        lag_index = 0;
        tb_slot = 5;
        attestation_op;
      }
  in
  match Accuser.build_entrapment_json ~branch:"BLhead" candidate with
  | None -> Alcotest.fail "expected an entrapment JSON"
  | Some (`O top) -> (
      let field k l = List.assoc_opt ~equal:String.equal k l in
      match field "contents" top with
      | Some (`A [`O content]) ->
          Alcotest.(check (option string))
            "kind"
            (Some "dal_entrapment_evidence")
            (match field "kind" content with
            | Some (`String s) -> Some s
            | _ -> None) ;
          (* attestation is inlined: has [operations] (single content), no
             [contents]. *)
          (match field "attestation" content with
          | Some (`O att) ->
              Alcotest.(check bool)
                "inlined attestation has [operations]"
                true
                (Option.is_some (field "operations" att)) ;
              Alcotest.(check bool)
                "inlined attestation drops [contents]"
                true
                (Option.is_none (field "contents" att)) ;
              Alcotest.(check bool)
                "inlined attestation keeps its own branch"
                true
                (match field "branch" att with
                | Some (`String "BLbranch") -> true
                | _ -> false)
          | _ -> Alcotest.fail "attestation not inlined") ;
          Alcotest.(check bool)
            "consensus_slot = tb_slot"
            true
            (match field "consensus_slot" content with
            | Some (`Float f) -> Compare.Int.(int_of_float f = 5)
            | _ -> false) ;
          Alcotest.(check bool)
            "line present"
            true
            (Option.is_some (field "line" content))
      | _ -> Alcotest.fail "unexpected contents shape")
  | Some _ -> Alcotest.fail "unexpected top-level shape"

let () =
  Alcotest.run
    ~__FILE__
    "zodal-node"
    [
      ( "accuser enumeration",
        [
          Alcotest.test_case
            "trap line -> candidate"
            `Quick
            test_candidate_produced;
          Alcotest.test_case
            "non-trap -> no candidate"
            `Quick
            test_no_candidate_when_not_trap;
          Alcotest.test_case
            "build entrapment JSON (inlined attestation)"
            `Quick
            test_build_entrapment_json;
        ] );
      ( "dal attestation bitset",
        [
          Alcotest.test_case "single chunk" `Quick test_decode_single_chunk;
          Alcotest.test_case "multi chunk" `Quick test_decode_multi_chunk;
          Alcotest.test_case "out of range" `Quick test_decode_out_of_range;
        ] );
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
