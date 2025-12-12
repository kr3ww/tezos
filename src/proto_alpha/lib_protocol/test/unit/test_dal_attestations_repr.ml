(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2025 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:  Protocol (dal attestations representation)
    Invocation: dune exec src/proto_alpha/lib_protocol/test/unit/main.exe \
                  -- --file test_dal_attestations_repr.ml
    Subject:    These unit tests check Dal_attestations_repr encoding and operations.
*)

open Protocol

let number_of_slots = 32

let number_of_lags = 4

(** Helper to create a slot index from an int *)
let slot_index_of_int i =
  match Dal_slot_index_repr.of_int ~number_of_slots i with
  | Ok idx -> idx
  | Error _ -> Alcotest.failf "Invalid slot index: %d" i

(** Helper for boolean assertions *)
let assert_equal_bool ~loc msg expected actual =
  Assert.equal ~loc Bool.equal msg Format.pp_print_bool expected actual

(** Helper for is_attested with pre-filled number_of_slots and number_of_lags *)
let is_attested t ~lag_index slot_index =
  Dal_attestations_repr.is_attested
    t
    ~number_of_slots
    ~number_of_lags
    ~lag_index
    (slot_index_of_int slot_index)

(** Helper for commit with pre-filled number_of_slots and number_of_lags *)
let commit t ~lag_index slot_index =
  Dal_attestations_repr.commit
    t
    ~number_of_slots
    ~number_of_lags
    ~lag_index
    (slot_index_of_int slot_index)

(** Test the example from the interface documentation:
    - number_of_lags = 4, number_of_slots = 32
    - Lag 0: empty
    - Lag 1: slots 0, 2 attested
    - Lag 2: empty
    - Lag 3: slots 0, 1 attested *)
let test_example_encoding () =
  let open Lwt_result_wrap_syntax in
  (* Build the example attestations structure *)
  let t = Dal_attestations_repr.empty in
  (* Lag 1: attest slots 0 and 2 *)
  let t = commit t ~lag_index:1 0 in
  let t = commit t ~lag_index:1 2 in
  (* Lag 3: attest slots 0 and 1 *)
  let t = commit t ~lag_index:3 0 in
  let t = commit t ~lag_index:3 1 in

  (* Check all combinations of lag_index and slot_index *)
  (* Expected attestations:
     - Lag 0: all empty (slots 0-31 not attested)
     - Lag 1: slots 0 and 2 attested, all others not attested
     - Lag 2: all empty (slots 0-31 not attested)
     - Lag 3: slots 0 and 1 attested, all others not attested *)

  (* Define expected attestations for each lag *)
  let expected lag_idx slot_idx =
    match lag_idx with
    | 0 -> false (* Lag 0: empty *)
    | 1 -> slot_idx = 0 || slot_idx = 2 (* Lag 1: slots 0 and 2 *)
    | 2 -> false (* Lag 2: empty *)
    | 3 -> slot_idx = 0 || slot_idx = 1 (* Lag 3: slots 0 and 1 *)
    | _ -> false
  in

  (* Check all lags *)
  let* () =
    List.iter_es
      (fun lag_idx ->
        List.iter_es
          (fun slot_idx ->
            let attested = is_attested t ~lag_index:lag_idx slot_idx in
            assert_equal_bool
              ~loc:__LOC__
              (Printf.sprintf "Lag %d, slot %d attestation" lag_idx slot_idx)
              (expected lag_idx slot_idx)
              attested)
          (0 -- (number_of_slots - 1)))
      (0 -- (number_of_lags - 1))
  in

  return_unit

(** Test that empty attestations work correctly *)
let test_empty () =
  let open Lwt_result_wrap_syntax in
  let t = Dal_attestations_repr.empty in

  (* Check that all lags and slots are not attested *)
  let* () =
    List.iter_es
      (fun lag_idx ->
        List.iter_es
          (fun slot_idx ->
            let attested = is_attested t ~lag_index:lag_idx slot_idx in
            assert_equal_bool
              ~loc:__LOC__
              (Printf.sprintf
                 "Empty attestation: lag %d, slot %d"
                 lag_idx
                 slot_idx)
              false
              attested)
          (0 -- (number_of_slots - 1)))
      (0 -- (number_of_lags - 1))
  in

  return_unit

(** Test committing the same slot multiple times (idempotent) *)
let test_commit_idempotent () =
  let open Lwt_result_wrap_syntax in
  let t = Dal_attestations_repr.empty in

  (* Commit slot 5 at lag 2 *)
  let t = commit t ~lag_index:2 5 in

  (* Commit the same slot again *)
  let t = commit t ~lag_index:2 5 in

  (* Check that slot 5 at lag 2 is attested *)
  let attested = is_attested t ~lag_index:2 5 in
  let* () =
    assert_equal_bool ~loc:__LOC__ "Slot 5 at lag 2 attestation" true attested
  in

  (* Check that other slots at lag 2 are not attested *)
  let* () =
    List.iter_es
      (fun slot_idx ->
        if slot_idx <> 5 then
          let attested = is_attested t ~lag_index:2 slot_idx in
          assert_equal_bool
            ~loc:__LOC__
            (Printf.sprintf "Slot %d at lag 2 attestation" slot_idx)
            false
            attested
        else return_unit)
      (0 -- (number_of_slots - 1))
  in

  return_unit

(** Test encoding and decoding *)
let test_encoding_roundtrip () =
  let open Lwt_result_wrap_syntax in
  (* Build a non-trivial attestations structure *)
  let t = Dal_attestations_repr.empty in
  let t = commit t ~lag_index:0 10 in
  let t = commit t ~lag_index:1 5 in
  let t = commit t ~lag_index:1 15 in
  let t = commit t ~lag_index:3 0 in

  (* Encode and decode *)
  let encoded =
    Data_encoding.Binary.to_bytes_exn Dal_attestations_repr.encoding t
  in
  let decoded =
    Data_encoding.Binary.of_bytes_exn Dal_attestations_repr.encoding encoded
  in

  (* Check that the decoded value has the same attestations *)
  let check_attestation lag_idx slot_idx expected =
    let attested_original = is_attested t ~lag_index:lag_idx slot_idx in
    let attested_decoded = is_attested decoded ~lag_index:lag_idx slot_idx in
    let* () =
      assert_equal_bool
        ~loc:__LOC__
        "is_attested"
        attested_original
        attested_decoded
    in
    assert_equal_bool
      ~loc:__LOC__
      "is_attested vs expected"
      expected
      attested_decoded
  in

  (* Check specific attestations *)
  let* () = check_attestation 0 10 true in
  let* () = check_attestation 0 5 false in
  let* () = check_attestation 1 5 true in
  let* () = check_attestation 1 15 true in
  let* () = check_attestation 1 10 false in
  let* () = check_attestation 2 0 false in
  let* () = check_attestation 3 0 true in
  let* () = check_attestation 3 1 false in

  return_unit

(** Test update_attestation fast path: non-empty → non-empty
    This tests the optimization where we update bits in place *)
let test_update_existing_attestation () =
  let open Lwt_result_wrap_syntax in
  (* Create an attestation at lag 1 with slot 5 *)
  let t = Dal_attestations_repr.empty in
  let t = commit t ~lag_index:1 5 in

  (* Verify slot 5 is attested *)
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Slot 5 initially attested"
      true
      (is_attested t ~lag_index:1 5)
  in

  (* Add more slots to the same lag (should use fast path) *)
  let t = commit t ~lag_index:1 10 in
  let t = commit t ~lag_index:1 15 in

  (* Verify all three slots are attested *)
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Slot 5 still attested"
      true
      (is_attested t ~lag_index:1 5)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Slot 10 attested"
      true
      (is_attested t ~lag_index:1 10)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Slot 15 attested"
      true
      (is_attested t ~lag_index:1 15)
  in

  (* Verify other slots are not attested *)
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Slot 0 not attested"
      false
      (is_attested t ~lag_index:1 0)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Slot 20 not attested"
      false
      (is_attested t ~lag_index:1 20)
  in

  return_unit

(** Test creating attestations at different lags (empty → non-empty path) *)
let test_multiple_lag_attestations () =
  let open Lwt_result_wrap_syntax in
  let t = Dal_attestations_repr.empty in

  (* Create attestations at different lags *)
  let t = commit t ~lag_index:0 1 in
  let t = commit t ~lag_index:2 2 in
  let t = commit t ~lag_index:3 3 in

  (* Verify each lag has only its attested slot *)
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Lag 0, slot 1"
      true
      (is_attested t ~lag_index:0 1)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Lag 0, slot 2"
      false
      (is_attested t ~lag_index:0 2)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Lag 1 empty"
      false
      (is_attested t ~lag_index:1 0)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Lag 2, slot 2"
      true
      (is_attested t ~lag_index:2 2)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Lag 3, slot 3"
      true
      (is_attested t ~lag_index:3 3)
  in

  return_unit

(** Test edge cases: first and last lag, first and last slot *)
let test_edge_cases () =
  let open Lwt_result_wrap_syntax in
  let t = Dal_attestations_repr.empty in

  (* Test first lag, first slot *)
  let t = commit t ~lag_index:0 0 in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "First lag, first slot"
      true
      (is_attested t ~lag_index:0 0)
  in

  (* Test last lag, last slot *)
  let t = commit t ~lag_index:(number_of_lags - 1) (number_of_slots - 1) in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Last lag, last slot"
      true
      (is_attested t ~lag_index:(number_of_lags - 1) (number_of_slots - 1))
  in

  (* Test first lag, last slot *)
  let t = commit t ~lag_index:0 (number_of_slots - 1) in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "First lag, last slot"
      true
      (is_attested t ~lag_index:0 (number_of_slots - 1))
  in

  (* Test last lag, first slot *)
  let t = commit t ~lag_index:(number_of_lags - 1) 0 in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Last lag, first slot"
      true
      (is_attested t ~lag_index:(number_of_lags - 1) 0)
  in

  return_unit

(** Test many slots attested at same lag (exercises fast path extensively) *)
let test_many_slots_same_lag () =
  let open Lwt_result_wrap_syntax in
  let t = Dal_attestations_repr.empty in

  (* Attest slots 0, 2, 4, 6, ... (even slots) at lag 2 *)
  let t =
    List.fold_left
      (fun acc slot_idx -> commit acc ~lag_index:2 slot_idx)
      t
      (List.filter (fun x -> x mod 2 = 0) (0 -- (number_of_slots - 1)))
  in

  (* Verify even slots are attested *)
  let* () =
    List.iter_es
      (fun slot_idx ->
        let expected = slot_idx mod 2 = 0 in
        let attested = is_attested t ~lag_index:2 slot_idx in
        assert_equal_bool
          ~loc:__LOC__
          (Printf.sprintf "Slot %d at lag 2" slot_idx)
          expected
          attested)
      (0 -- (number_of_slots - 1))
  in

  (* Verify lag 2 doesn't affect other lags *)
  let* () =
    List.iter_es
      (fun lag_idx ->
        if lag_idx <> 2 then
          let attested = is_attested t ~lag_index:lag_idx 0 in
          assert_equal_bool
            ~loc:__LOC__
            (Printf.sprintf "Slot 0 at lag %d should be empty" lag_idx)
            false
            attested
        else return_unit)
      (0 -- (number_of_lags - 1))
  in

  return_unit

(** Test size calculation *)
let test_size_calculation () =
  let open Lwt_result_wrap_syntax in
  (* Empty bitset should be small *)
  let t_empty = Dal_attestations_repr.empty in
  let size_empty = Dal_attestations_repr.occupied_size_in_bits t_empty in
  let* () =
    Assert.equal
      ~loc:__LOC__
      Int.equal
      "Empty size"
      Format.pp_print_int
      0
      size_empty
  in

  (* Expected max size *)
  let expected_max =
    Dal_attestations_repr.expected_max_size_in_bits
      ~number_of_slots
      ~number_of_lags
  in
  let* () =
    Assert.equal
      ~loc:__LOC__
      Int.equal
      "Expected max size"
      Format.pp_print_int
      (number_of_lags * (1 + number_of_slots))
      expected_max
  in

  (* Create attestations and check size grows *)
  let t = commit t_empty ~lag_index:1 5 in
  let size_one = Dal_attestations_repr.occupied_size_in_bits t in
  let* () =
    if size_one > size_empty then return_unit
    else
      failwith
        "Size should grow after first commit: %d <= %d"
        size_one
        size_empty
  in

  (* Add more attestations *)
  let t = commit t ~lag_index:2 10 in
  let size_two = Dal_attestations_repr.occupied_size_in_bits t in
  let* () =
    if size_two > size_one then return_unit
    else
      failwith
        "Size should grow after second commit: %d <= %d"
        size_two
        size_one
  in

  return_unit

(** Test complex pattern: interleaved lags and slots.
    The commits are shuffled to test the slow path (inserting attestations
    in the middle of the bitset, which requires shifting existing data). *)
let test_complex_pattern () =
  let open Lwt_result_wrap_syntax in
  let t = Dal_attestations_repr.empty in

  (* Build a complex pattern:
     - Lag 0: slots 1, 3, 5
     - Lag 1: slot 10
     - Lag 2: empty
     - Lag 3: slots 0, 15, 31

     Order is shuffled to exercise the slow path: inserting lag 0 after lag 3
     exists forces shifting lag 3's data, and inserting lag 1 between them
     forces another shift. *)
  let t = commit t ~lag_index:3 15 in
  let t = commit t ~lag_index:0 5 in
  let t = commit t ~lag_index:0 1 in
  let t = commit t ~lag_index:3 0 in
  let t = commit t ~lag_index:1 10 in
  let t = commit t ~lag_index:0 3 in
  let t = commit t ~lag_index:3 31 in

  (* Verify the pattern *)
  let check_slot lag slot expected =
    let attested = is_attested t ~lag_index:lag slot in
    assert_equal_bool
      ~loc:__LOC__
      (Printf.sprintf "Lag %d, slot %d" lag slot)
      expected
      attested
  in

  let* () = check_slot 0 1 true in
  let* () = check_slot 0 3 true in
  let* () = check_slot 0 5 true in
  let* () = check_slot 0 0 false in
  let* () = check_slot 0 2 false in
  let* () = check_slot 1 10 true in
  let* () = check_slot 1 0 false in
  let* () = check_slot 2 0 false in
  let* () = check_slot 2 10 false in
  let* () = check_slot 3 0 true in
  let* () = check_slot 3 15 true in
  let* () = check_slot 3 31 true in
  let* () = check_slot 3 1 false in

  return_unit

(** Test Slot_availability.intersection

    Recall:
    - Slot_availability.t: lag_index i corresponds to lag (i+1)
    - Dal_attestations_repr.t (attestations): lag_index i corresponds to attestation_lags[i]

    Example with attestation_lags = [1; 3; 5; 8]:
    - sa: lag_index 0 -> lag 1, ..., lag_index 7 -> lag 8
    - att: lag_index 0 -> lag 1, lag_index 1 -> lag 3, lag_index 2 -> lag 5, lag_index 3 -> lag 8

    So the intersection should match:
    - sa lag_index 0 (lag 1) with att lag_index 0 (lag 1)
    - sa lag_index 2 (lag 3) with att lag_index 1 (lag 3)
    - sa lag_index 4 (lag 5) with att lag_index 2 (lag 5)
    - sa lag_index 7 (lag 8) with att lag_index 3 (lag 8)

    We add MANY slots at non-overlapping lags (2, 4, 6, 7) to ensure
    they don't accidentally appear in the intersection result.
*)
let test_intersection_basic () =
  let open Lwt_result_wrap_syntax in
  (* Use attestation_lags = [1; 3; 5; 8], meaning attestation_lag (max) = 8 *)
  let attestation_lags = [1; 3; 5; 8] in
  (* number_of_lags for sa = max(attestation_lags) = 8 *)
  let number_of_lags_sa = 8 in
  (* number_of_lags for att = List.length attestation_lags = 4 *)
  let number_of_lags_att = List.length attestation_lags in

  let slot_index_of i =
    match Dal_slot_index_repr.of_int ~number_of_slots i with
    | Ok idx -> idx
    | Error _ -> Alcotest.failf "Invalid slot index: %d" i
  in

  (* Helper to commit multiple slots at a given lag_index *)
  let commit_slots_sa sa ~lag_index slots =
    List.fold_left
      (fun sa slot ->
        Dal_attestations_repr.Slot_availability.commit
          sa
          ~number_of_slots
          ~number_of_lags:number_of_lags_sa
          ~lag_index
          (slot_index_of slot))
      sa
      slots
  in

  let commit_slots_att att ~lag_index slots =
    List.fold_left
      (fun att slot ->
        Dal_attestations_repr.commit
          att
          ~number_of_slots
          ~number_of_lags:number_of_lags_att
          ~lag_index
          (slot_index_of slot))
      att
      slots
  in

  (* Build Slot_availability (sa) with slots at ALL lags 1-8:
     - lag_index 0 (lag 1): slots 0, 5, 10 - OVERLAPS with att lag_index 0
     - lag_index 1 (lag 2): MANY slots: 0,1,2,3,4,5,6,7,8,9 - NOT in attestation_lags
     - lag_index 2 (lag 3): slots 0, 5, 10, 15 - OVERLAPS with att lag_index 1
     - lag_index 3 (lag 4): MANY slots: 10,11,12,13,14,15,16 - NOT in attestation_lags
     - lag_index 4 (lag 5): slots 5, 15, 25 - OVERLAPS with att lag_index 2
     - lag_index 5 (lag 6): MANY slots: 20,21,22,23,24,25,26,27 - NOT in attestation_lags
     - lag_index 6 (lag 7): MANY slots: 0,1,2,3,4,5,6,7,8,9,10 - NOT in attestation_lags
     - lag_index 7 (lag 8): slots 0, 10, 20, 30 - OVERLAPS with att lag_index 3 *)
  let sa = Dal_attestations_repr.Slot_availability.empty in
  let sa = commit_slots_sa sa ~lag_index:0 [0; 5; 10] in
  let sa = commit_slots_sa sa ~lag_index:1 [0; 1; 2; 3; 4; 5; 6; 7; 8; 9] in
  let sa = commit_slots_sa sa ~lag_index:2 [0; 5; 10; 15] in
  let sa = commit_slots_sa sa ~lag_index:3 [10; 11; 12; 13; 14; 15; 16] in
  let sa = commit_slots_sa sa ~lag_index:4 [5; 15; 25] in
  let sa = commit_slots_sa sa ~lag_index:5 [20; 21; 22; 23; 24; 25; 26; 27] in
  let sa = commit_slots_sa sa ~lag_index:6 [0; 1; 2; 3; 4; 5; 6; 7; 8; 9; 10] in
  let sa = commit_slots_sa sa ~lag_index:7 [0; 10; 20; 30] in

  (* Build baker attestations (att):
     - lag_index 0 (lag 1): slots 5, 10, 20
     - lag_index 1 (lag 3): slots 5, 10
     - lag_index 2 (lag 5): slots 5, 25, 30
     - lag_index 3 (lag 8): slots 10, 20, 25 *)
  let att = Dal_attestations_repr.empty in
  let att = commit_slots_att att ~lag_index:0 [5; 10; 20] in
  let att = commit_slots_att att ~lag_index:1 [5; 10] in
  let att = commit_slots_att att ~lag_index:2 [5; 25; 30] in
  let att = commit_slots_att att ~lag_index:3 [10; 20; 25] in

  (* Compute intersection *)
  let result =
    Dal_attestations_repr.Slot_availability.intersection
      sa
      att
      ~number_of_slots
      ~attestation_lags
  in

  (* Expected intersection:
     - lag 1 (sa lag_index 0, att lag_index 0):
       sa has {0, 5, 10}, att has {5, 10, 20} -> intersection = {5, 10}
     - lag 3 (sa lag_index 2, att lag_index 1):
       sa has {0, 5, 10, 15}, att has {5, 10} -> intersection = {5, 10}
     - lag 5 (sa lag_index 4, att lag_index 2):
       sa has {5, 15, 25}, att has {5, 25, 30} -> intersection = {5, 25}
     - lag 8 (sa lag_index 7, att lag_index 3):
       sa has {0, 10, 20, 30}, att has {10, 20, 25} -> intersection = {10, 20}

     All other lag_indexes should be empty in the result:
     - lag_index 1, 3, 5, 6 should have NO attested slots *)
  let is_attested_result lag_index slot =
    Dal_attestations_repr.Slot_availability.is_attested
      result
      ~number_of_slots
      ~number_of_lags:number_of_lags_sa
      ~lag_index
      (slot_index_of slot)
  in

  (* Check lag_index 0 (lag 1) - should have intersection {5, 10} *)
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 0, slot 0 (sa only)"
      false
      (is_attested_result 0 0)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 0, slot 5 (both)"
      true
      (is_attested_result 0 5)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 0, slot 10 (both)"
      true
      (is_attested_result 0 10)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 0, slot 20 (att only)"
      false
      (is_attested_result 0 20)
  in

  (* Check lag_index 2 (lag 3) - should have intersection {5, 10} *)
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 2, slot 0 (sa only)"
      false
      (is_attested_result 2 0)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 2, slot 5 (both)"
      true
      (is_attested_result 2 5)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 2, slot 10 (both)"
      true
      (is_attested_result 2 10)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 2, slot 15 (sa only)"
      false
      (is_attested_result 2 15)
  in

  (* Check lag_index 4 (lag 5) - should have intersection {5, 25} *)
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 4, slot 5 (both)"
      true
      (is_attested_result 4 5)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 4, slot 15 (sa only)"
      false
      (is_attested_result 4 15)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 4, slot 25 (both)"
      true
      (is_attested_result 4 25)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 4, slot 30 (att only)"
      false
      (is_attested_result 4 30)
  in

  (* Check lag_index 7 (lag 8) - should have intersection {10, 20} *)
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 7, slot 0 (sa only)"
      false
      (is_attested_result 7 0)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 7, slot 10 (both)"
      true
      (is_attested_result 7 10)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 7, slot 20 (both)"
      true
      (is_attested_result 7 20)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 7, slot 25 (att only)"
      false
      (is_attested_result 7 25)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Intersection lag 7, slot 30 (sa only)"
      false
      (is_attested_result 7 30)
  in

  (* Check lag_index 1 (lag 2) - NOT in attestation_lags, should be empty
     even though sa has MANY slots here *)
  let* () =
    List.iter_es
      (fun slot ->
        assert_equal_bool
          ~loc:__LOC__
          (Printf.sprintf "Intersection lag 1, slot %d (not in att_lags)" slot)
          false
          (is_attested_result 1 slot))
      [0; 1; 2; 3; 4; 5; 6; 7; 8; 9]
  in

  (* Check lag_index 3 (lag 4) - NOT in attestation_lags, should be empty *)
  let* () =
    List.iter_es
      (fun slot ->
        assert_equal_bool
          ~loc:__LOC__
          (Printf.sprintf "Intersection lag 3, slot %d (not in att_lags)" slot)
          false
          (is_attested_result 3 slot))
      [10; 11; 12; 13; 14; 15; 16]
  in

  (* Check lag_index 5 (lag 6) - NOT in attestation_lags, should be empty *)
  let* () =
    List.iter_es
      (fun slot ->
        assert_equal_bool
          ~loc:__LOC__
          (Printf.sprintf "Intersection lag 5, slot %d (not in att_lags)" slot)
          false
          (is_attested_result 5 slot))
      [20; 21; 22; 23; 24; 25; 26; 27]
  in

  (* Check lag_index 6 (lag 7) - NOT in attestation_lags, should be empty *)
  let* () =
    List.iter_es
      (fun slot ->
        assert_equal_bool
          ~loc:__LOC__
          (Printf.sprintf "Intersection lag 6, slot %d (not in att_lags)" slot)
          false
          (is_attested_result 6 slot))
      [0; 1; 2; 3; 4; 5; 6; 7; 8; 9; 10]
  in

  return_unit

(** Test intersection with single lag (common case) *)
let test_intersection_single_lag () =
  let open Lwt_result_wrap_syntax in
  (* attestation_lags = [5], attestation_lag = 5 *)
  let attestation_lags = [5] in
  let attestation_lag = 5 in
  let number_of_lags_sa = attestation_lag in
  let number_of_lags_att = 1 in

  let slot_index_of i =
    match Dal_slot_index_repr.of_int ~number_of_slots i with
    | Ok idx -> idx
    | Error _ -> Alcotest.failf "Invalid slot index: %d" i
  in

  (* Build sa: lag_index 4 (lag 5) has slots 1, 3, 5, 7 *)
  let sa = Dal_attestations_repr.Slot_availability.empty in
  let sa =
    List.fold_left
      (fun sa slot ->
        Dal_attestations_repr.Slot_availability.commit
          sa
          ~number_of_slots
          ~number_of_lags:number_of_lags_sa
          ~lag_index:4
          (slot_index_of slot))
      sa
      [1; 3; 5; 7]
  in

  (* Build att: lag_index 0 (lag 5) has slots 3, 5, 9 *)
  let att = Dal_attestations_repr.empty in
  let att =
    List.fold_left
      (fun att slot ->
        Dal_attestations_repr.commit
          att
          ~number_of_slots
          ~number_of_lags:number_of_lags_att
          ~lag_index:0
          (slot_index_of slot))
      att
      [3; 5; 9]
  in

  (* Compute intersection *)
  let result =
    Dal_attestations_repr.Slot_availability.intersection
      sa
      att
      ~number_of_slots
      ~attestation_lags
  in

  (* Expected: lag_index 4 has slots 3, 5 (intersection of {1,3,5,7} and {3,5,9}) *)
  let is_attested_result slot =
    Dal_attestations_repr.Slot_availability.is_attested
      result
      ~number_of_slots
      ~number_of_lags:number_of_lags_sa
      ~lag_index:4
      (slot_index_of slot)
  in

  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Slot 1 (sa only)"
      false
      (is_attested_result 1)
  in
  let* () =
    assert_equal_bool ~loc:__LOC__ "Slot 3 (both)" true (is_attested_result 3)
  in
  let* () =
    assert_equal_bool ~loc:__LOC__ "Slot 5 (both)" true (is_attested_result 5)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Slot 7 (sa only)"
      false
      (is_attested_result 7)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Slot 9 (att only)"
      false
      (is_attested_result 9)
  in

  return_unit

(** Test intersection with empty inputs *)
let test_intersection_empty () =
  let open Lwt_result_wrap_syntax in
  let attestation_lags = [3] in
  let attestation_lag = 3 in
  let number_of_lags_sa = attestation_lag in
  let number_of_lags_att = 1 in

  let slot_index_of i =
    match Dal_slot_index_repr.of_int ~number_of_slots i with
    | Ok idx -> idx
    | Error _ -> Alcotest.failf "Invalid slot index: %d" i
  in

  (* Test 1: Empty sa, non-empty att *)
  let sa_empty = Dal_attestations_repr.Slot_availability.empty in
  let att =
    Dal_attestations_repr.commit
      Dal_attestations_repr.empty
      ~number_of_slots
      ~number_of_lags:number_of_lags_att
      ~lag_index:0
      (slot_index_of 5)
  in
  let result1 =
    Dal_attestations_repr.Slot_availability.intersection
      sa_empty
      att
      ~number_of_slots
      ~attestation_lags
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Empty sa: slot 5 not in intersection"
      false
      (Dal_attestations_repr.Slot_availability.is_attested
         result1
         ~number_of_slots
         ~number_of_lags:number_of_lags_sa
         ~lag_index:2
         (slot_index_of 5))
  in

  (* Test 2: Non-empty sa, empty att *)
  let sa =
    Dal_attestations_repr.Slot_availability.commit
      Dal_attestations_repr.Slot_availability.empty
      ~number_of_slots
      ~number_of_lags:number_of_lags_sa
      ~lag_index:2
      (slot_index_of 5)
  in
  let att_empty = Dal_attestations_repr.empty in
  let result2 =
    Dal_attestations_repr.Slot_availability.intersection
      sa
      att_empty
      ~number_of_slots
      ~attestation_lags
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Empty att: slot 5 not in intersection"
      false
      (Dal_attestations_repr.Slot_availability.is_attested
         result2
         ~number_of_slots
         ~number_of_lags:number_of_lags_sa
         ~lag_index:2
         (slot_index_of 5))
  in

  (* Test 3: Both empty *)
  let result3 =
    Dal_attestations_repr.Slot_availability.intersection
      sa_empty
      att_empty
      ~number_of_slots
      ~attestation_lags
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Both empty: slot 5 not in intersection"
      false
      (Dal_attestations_repr.Slot_availability.is_attested
         result3
         ~number_of_slots
         ~number_of_lags:number_of_lags_sa
         ~lag_index:2
         (slot_index_of 5))
  in

  return_unit

let tests =
  [
    Tztest.tztest "example encoding from interface" `Quick test_example_encoding;
    Tztest.tztest "empty attestations" `Quick test_empty;
    Tztest.tztest "commit is idempotent" `Quick test_commit_idempotent;
    Tztest.tztest "encoding roundtrip" `Quick test_encoding_roundtrip;
    Tztest.tztest
      "update existing attestation (fast path)"
      `Quick
      test_update_existing_attestation;
    Tztest.tztest
      "multiple lag attestations"
      `Quick
      test_multiple_lag_attestations;
    Tztest.tztest "edge cases" `Quick test_edge_cases;
    Tztest.tztest "many slots at same lag" `Quick test_many_slots_same_lag;
    Tztest.tztest "size calculation" `Quick test_size_calculation;
    Tztest.tztest "complex pattern" `Quick test_complex_pattern;
    Tztest.tztest
      "intersection basic (multiple lags)"
      `Quick
      test_intersection_basic;
    Tztest.tztest "intersection single lag" `Quick test_intersection_single_lag;
    Tztest.tztest
      "intersection with empty inputs"
      `Quick
      test_intersection_empty;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("dal attestations repr", tests)]
  |> Lwt_main.run
