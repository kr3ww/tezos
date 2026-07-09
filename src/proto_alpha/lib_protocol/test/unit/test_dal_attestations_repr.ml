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
    Subject:    These unit tests check Dal_attestations_repr encoding and operations,
                including the ZODA two-bits-per-slot (Row/Col) layout and the
                per-dimension attestation accountability (HLP step 10).
*)

open Protocol
module D = Dal_attestations_repr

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

let assert_equal_int ~loc msg expected actual =
  Assert.equal ~loc Int.equal msg Format.pp_print_int expected actual

let pp_int_list fmt l =
  Format.fprintf
    fmt
    "[%a]"
    Format.(pp_print_list ~pp_sep:(fun fmt () -> fprintf fmt ";") pp_print_int)
    l

let assert_equal_decoded_attestations ~loc msg expected actual =
  let open D in
  let pp_unfolded fmt {lag_index; row_slot_indices; col_slot_indices} =
    Format.fprintf
      fmt
      "{lag = %d; rows = %a; cols = %a}"
      lag_index
      pp_int_list
      row_slot_indices
      pp_int_list
      col_slot_indices
  in
  let equal a b =
    Int.equal a.lag_index b.lag_index
    && List.equal Int.equal a.row_slot_indices b.row_slot_indices
    && List.equal Int.equal a.col_slot_indices b.col_slot_indices
  in
  Assert.equal
    ~loc
    (List.equal equal)
    msg
    (Format.pp_print_list pp_unfolded)
    expected
    actual

(** Helper for is_attested with pre-filled number_of_slots and number_of_lags.
    Defaults to the [Row] dimension. *)
let is_attested ?(dimension = D.Row) t ~lag_index slot_index =
  D.is_attested
    t
    ~number_of_slots
    ~number_of_lags
    ~lag_index
    ~dimension
    (slot_index_of_int slot_index)

(** Helper for commit with pre-filled number_of_slots and number_of_lags.
    Defaults to the [Row] dimension. *)
let commit ?(dimension = D.Row) t ~lag_index slot_index =
  D.commit
    t
    ~number_of_slots
    ~number_of_lags
    ~lag_index
    ~dimension
    (slot_index_of_int slot_index)

let decode t = D.decode ~number_of_slots ~number_of_lags t

(** Helpers for the [Slot_availability] bitset (block metadata), which is a
    separate 1-bit-per-slot encoding with its own decode (no per-dimension
    split), as opposed to the 2-bit attestation bitset above. *)
let availability_commit t ~lag_index slot =
  D.Slot_availability.commit
    t
    ~number_of_slots
    ~number_of_lags
    ~lag_index
    (slot_index_of_int slot)

let availability_decode t =
  D.Slot_availability.decode t ~number_of_slots ~number_of_lags

let assert_equal_decoded_availability ~loc msg expected actual =
  let open D.Slot_availability in
  let pp_unfolded fmt {lag_index; slot_indices} =
    Format.fprintf
      fmt
      "{lag = %d; slots = %a}"
      lag_index
      pp_int_list
      slot_indices
  in
  let equal a b =
    Int.equal a.lag_index b.lag_index
    && List.equal Int.equal a.slot_indices b.slot_indices
  in
  Assert.equal
    ~loc
    (List.equal equal)
    msg
    (Format.pp_print_list pp_unfolded)
    expected
    actual

(** Test the example from the interface documentation, on the [Row] dimension. *)
let test_example_encoding () =
  let open Lwt_result_wrap_syntax in
  let t = D.empty in
  let t = commit t ~lag_index:1 0 in
  let t = commit t ~lag_index:1 2 in
  let t = commit t ~lag_index:3 0 in
  let t = commit t ~lag_index:3 1 in
  let expected lag_idx slot_idx =
    match lag_idx with
    | 1 -> slot_idx = 0 || slot_idx = 2
    | 3 -> slot_idx = 0 || slot_idx = 1
    | _ -> false
  in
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
  let t = D.empty in
  let* () =
    List.iter_es
      (fun lag_idx ->
        List.iter_es
          (fun slot_idx ->
            let* () =
              assert_equal_bool
                ~loc:__LOC__
                (Printf.sprintf "Empty (row): lag %d, slot %d" lag_idx slot_idx)
                false
                (is_attested t ~lag_index:lag_idx slot_idx)
            in
            assert_equal_bool
              ~loc:__LOC__
              (Printf.sprintf "Empty (col): lag %d, slot %d" lag_idx slot_idx)
              false
              (is_attested ~dimension:D.Col t ~lag_index:lag_idx slot_idx))
          (0 -- (number_of_slots - 1)))
      (0 -- (number_of_lags - 1))
  in
  return_unit

(** ZODA: the two bits of a slot are independent. Setting the row bit of a slot
    must NOT set its column bit, nor any other slot's bit. This test is also a
    planted-fault guard: if [commit]/[is_attested] ignored the [~dimension]
    argument (and shared one bit per slot), the [Col] reads would wrongly be
    [true]. *)
let test_dimension_independence () =
  let open Lwt_result_wrap_syntax in
  let t = D.empty in
  (* set the ROW bit of slot 5 at lag 1 *)
  let t = commit ~dimension:D.Row t ~lag_index:1 5 in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "row of slot 5 set"
      true
      (is_attested ~dimension:D.Row t ~lag_index:1 5)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "col of slot 5 NOT set"
      false
      (is_attested ~dimension:D.Col t ~lag_index:1 5)
  in
  (* neighbouring slots untouched in both dimensions *)
  let* () =
    List.iter_es
      (fun slot ->
        let* () =
          assert_equal_bool
            ~loc:__LOC__
            (Printf.sprintf "row of slot %d untouched" slot)
            false
            (is_attested ~dimension:D.Row t ~lag_index:1 slot)
        in
        assert_equal_bool
          ~loc:__LOC__
          (Printf.sprintf "col of slot %d untouched" slot)
          false
          (is_attested ~dimension:D.Col t ~lag_index:1 slot))
      [4; 6; 0]
  in
  (* now set the COL bit of slot 5: both bits set, independently *)
  let t = commit ~dimension:D.Col t ~lag_index:1 5 in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "row of slot 5 still set"
      true
      (is_attested ~dimension:D.Row t ~lag_index:1 5)
  in
  assert_equal_bool
    ~loc:__LOC__
    "col of slot 5 now set"
    true
    (is_attested ~dimension:D.Col t ~lag_index:1 5)

(** Decode returns the row and column slot indices separately. *)
let test_decode_per_dimension () =
  let t = D.empty in
  let t = commit ~dimension:D.Row t ~lag_index:0 1 in
  let t = commit ~dimension:D.Row t ~lag_index:0 3 in
  let t = commit ~dimension:D.Col t ~lag_index:0 2 in
  let t = commit ~dimension:D.Col t ~lag_index:0 3 in
  let t = commit ~dimension:D.Row t ~lag_index:2 10 in
  match decode t with
  | Error _ -> Alcotest.fail "Cannot decode DAL attestation"
  | Ok decoded ->
      assert_equal_decoded_attestations
        ~loc:__LOC__
        ""
        [
          {lag_index = 0; row_slot_indices = [1; 3]; col_slot_indices = [2; 3]};
          {lag_index = 2; row_slot_indices = [10]; col_slot_indices = []};
        ]
        decoded

(** Test committing the same (slot, dimension) multiple times (idempotent) *)
let test_commit_idempotent () =
  let open Lwt_result_wrap_syntax in
  let t = D.empty in
  let t = commit t ~lag_index:2 5 in
  let t = commit t ~lag_index:2 5 in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "Slot 5 at lag 2 attestation"
      true
      (is_attested t ~lag_index:2 5)
  in
  List.iter_es
    (fun slot_idx ->
      if slot_idx <> 5 then
        assert_equal_bool
          ~loc:__LOC__
          (Printf.sprintf "Slot %d at lag 2 attestation" slot_idx)
          false
          (is_attested t ~lag_index:2 slot_idx)
      else return_unit)
    (0 -- (number_of_slots - 1))

(** Test encoding and decoding round-trip across both dimensions. *)
let test_encoding_roundtrip () =
  let open Lwt_result_wrap_syntax in
  let t = D.empty in
  let t = commit ~dimension:D.Row t ~lag_index:0 10 in
  let t = commit ~dimension:D.Col t ~lag_index:0 10 in
  let t = commit ~dimension:D.Row t ~lag_index:1 5 in
  let t = commit ~dimension:D.Col t ~lag_index:1 15 in
  let t = commit ~dimension:D.Row t ~lag_index:3 0 in
  let encoded = Data_encoding.Binary.to_bytes_exn D.encoding t in
  let decoded = Data_encoding.Binary.of_bytes_exn D.encoding encoded in
  let check dimension lag_idx slot_idx expected =
    let* () =
      assert_equal_bool
        ~loc:__LOC__
        "is_attested original vs decoded"
        (is_attested ~dimension t ~lag_index:lag_idx slot_idx)
        (is_attested ~dimension decoded ~lag_index:lag_idx slot_idx)
    in
    assert_equal_bool
      ~loc:__LOC__
      "is_attested vs expected"
      expected
      (is_attested ~dimension decoded ~lag_index:lag_idx slot_idx)
  in
  let* () = check D.Row 0 10 true in
  let* () = check D.Col 0 10 true in
  let* () = check D.Col 0 5 false in
  let* () = check D.Row 1 5 true in
  let* () = check D.Col 1 5 false in
  let* () = check D.Col 1 15 true in
  let* () = check D.Row 3 0 true in
  let* () = check D.Col 3 0 false in
  return_unit

(** Complex pattern with shuffled commits over both dimensions, exercising the
    slow path (inserting lags out of order). *)
let test_complex_pattern () =
  let t = D.empty in
  let t = commit ~dimension:D.Row t ~lag_index:3 15 in
  let t = commit ~dimension:D.Col t ~lag_index:0 5 in
  let t = commit ~dimension:D.Row t ~lag_index:0 1 in
  let t = commit ~dimension:D.Row t ~lag_index:3 0 in
  let t = commit ~dimension:D.Col t ~lag_index:1 10 in
  let t = commit ~dimension:D.Row t ~lag_index:0 3 in
  let t = commit ~dimension:D.Col t ~lag_index:3 31 in
  match decode t with
  | Error _ -> Alcotest.fail "Cannot decode DAL attestation"
  | Ok decoded ->
      assert_equal_decoded_attestations
        ~loc:__LOC__
        ""
        [
          {lag_index = 0; row_slot_indices = [1; 3]; col_slot_indices = [5]};
          {lag_index = 1; row_slot_indices = []; col_slot_indices = [10]};
          {lag_index = 3; row_slot_indices = [0; 15]; col_slot_indices = [31]};
        ]
        decoded

(** Test edge cases: first and last lag, first and last slot, both dimensions. *)
let test_edge_cases () =
  let open Lwt_result_wrap_syntax in
  let t = D.empty in
  let t = commit ~dimension:D.Col t ~lag_index:0 0 in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "first lag, first slot, col"
      true
      (is_attested ~dimension:D.Col t ~lag_index:0 0)
  in
  let t =
    commit
      ~dimension:D.Row
      t
      ~lag_index:(number_of_lags - 1)
      (number_of_slots - 1)
  in
  assert_equal_bool
    ~loc:__LOC__
    "last lag, last slot, row"
    true
    (is_attested
       ~dimension:D.Row
       t
       ~lag_index:(number_of_lags - 1)
       (number_of_slots - 1))

(** Test size calculation; with two bits per slot, the data section is twice as
    wide. *)
let test_size_calculation () =
  let open Lwt_result_wrap_syntax in
  let t_empty = D.empty in
  let* () =
    assert_equal_int
      ~loc:__LOC__
      "Empty size"
      0
      (D.occupied_size_in_bits t_empty)
  in
  let expected_max =
    (* number_of_lags prefix bits + per-lag chunks over [2 * number_of_slots]
       data bits, each chunk 8 bits. *)
    number_of_lags + (number_of_lags * (((2 * number_of_slots) + 6) / 7) * 8)
  in
  let* () =
    assert_equal_int
      ~loc:__LOC__
      "Expected max size"
      expected_max
      (D.expected_max_size_in_bits ~number_of_slots ~number_of_lags)
  in
  let t = commit t_empty ~lag_index:1 5 in
  let* () =
    if D.occupied_size_in_bits t > 0 then return_unit
    else failwith "Size should grow after first commit"
  in
  return_unit

(* ----- Out-of-window / non-decodable battery (adversarial) ----- *)

(** A valid attestation with a spurious bit set far past its occupied size must
    be rejected by decode. *)
let test_out_of_window_failure () =
  let open Lwt_result_syntax in
  let t = commit (commit D.empty ~lag_index:0 1) ~lag_index:0 11 in
  (* sanity: it decodes *)
  let* () =
    match decode t with
    | Error _ -> Alcotest.fail "Cannot decode a valid bitset"
    | Ok decoded ->
        assert_equal_decoded_attestations
          ~loc:__LOC__
          ""
          [{lag_index = 0; row_slot_indices = [1; 11]; col_slot_indices = []}]
          decoded
  in
  (* add a spurious bit well past the occupied size *)
  let z = D.Internal_for_tests.to_z t in
  let shift = D.occupied_size_in_bits t + 10 in
  let spurious = Z.(z + shift_left one shift) in
  let*? t' = Environment.wrap_tzresult (D.Internal_for_tests.of_z spurious) in
  Assert.error
    ~loc:__LOC__
    (Environment.wrap_tzresult (decode t'))
    (fun _ -> true)

(** Build a non-decodable attestation bitset that passes the size check, by
    putting [max_chunks + 1] non-last chunks in lag 0. With two bits per slot,
    [max_chunks = ceil(2 * number_of_slots / 7)]. *)
let make_non_decodable_attestation ~number_of_lags ~number_of_slots =
  let open Result_syntax in
  let max_chunks = ((2 * number_of_slots) + 6) / 7 in
  let nb_bad_chunks = max_chunks + 1 in
  let z_repr =
    let chunk_bit_positions =
      List.map
        (fun chunk_idx ->
          let chunk_start = number_of_lags + (chunk_idx * 8) in
          chunk_start + 5)
        (0 -- (nb_bad_chunks - 1))
    in
    List.fold_left
      (fun acc pos -> Z.(logor acc (shift_left one pos)))
      Z.one
      chunk_bit_positions
  in
  let* bitset = Environment.Bitset.from_z z_repr in
  let size = Environment.Bitset.occupied_size_in_bits bitset in
  let max_size = D.expected_max_size_in_bits ~number_of_slots ~number_of_lags in
  assert (Compare.Int.(size <= max_size)) ;
  return z_repr

(** A correctly-sized but non-decodable attestation is rejected both by
    [Dal_apply.validate_attestations] and by
    [Accountability.record_number_of_attested_shards]. *)
let test_non_decodable_correct_size () =
  let open Lwt_result_syntax in
  let* b, _contract = Context.init1 () in
  let* inc = Incremental.begin_construction b in
  let ctxt = Incremental.alpha_ctxt inc in
  let ctxt_number_of_slots = Alpha_context.Constants.dal_number_of_slots ctxt in
  let ctxt_number_of_lags = Alpha_context.Constants.dal_number_of_lags ctxt in
  let*? t =
    Environment.wrap_tzresult
    @@
    let open Result_syntax in
    let* z_repr =
      make_non_decodable_attestation
        ~number_of_lags:ctxt_number_of_lags
        ~number_of_slots:ctxt_number_of_slots
    in
    Alpha_context.Dal.Attestations.Internal_for_tests.of_z z_repr
  in
  let consensus_key =
    let open Account in
    Alpha_context.Consensus_key.
      {
        delegate = Implicit_account_repr.Forbidden.of_pkh dummy_account.pkh;
        consensus_pk = dummy_account.pk;
        consensus_pkh = dummy_account.pkh;
        companion_pk = None;
        companion_pkh = None;
      }
  in
  let attestation_level = Alpha_context.Level.current ctxt in
  let validate_result =
    Dal_apply.validate_attestations
      ctxt
      ~attestation_level:attestation_level.level
      consensus_key
      t
  in
  let* () =
    Assert.error
      ~loc:__LOC__
      (Environment.wrap_tzresult validate_result)
      (fun _ -> true)
  in
  let*? t2 =
    Environment.wrap_tzresult
    @@
    let open Result_syntax in
    let* z_repr =
      make_non_decodable_attestation ~number_of_lags ~number_of_slots
    in
    D.Internal_for_tests.of_z z_repr
  in
  let accountability = D.Accountability.init ~number_of_slots ~number_of_lags in
  let delegate = Implicit_account_repr.zero in
  let attested_level = Raw_level_repr.of_int32_exn 100l in
  let result =
    D.Accountability.record_number_of_attested_shards
      accountability
      ~number_of_slots
      ~attestation_lag:1
      ~lags:[1]
      ~delegate
      ~attested_level
      t2
      Raw_level_repr.Map.empty
  in
  Assert.error ~loc:__LOC__ (Environment.wrap_tzresult result) (function
    | Environment.Ecoproto_error (D.Dal_invalid_attestation_bitset _) -> true
    | _ -> false)

(* ----- Per-dimension accountability + split threshold (HLP step 10) ----- *)

let pkh n =
  let pkh, _, _ =
    Signature.generate_key ~seed:(Bytes.make 32 (Char.chr n)) ()
  in
  Implicit_account_repr.Forbidden.of_pkh pkh

(** [record_number_of_attested_shards] records the row- and column-bit attesters
    of a slot independently. *)
let test_accountability_records_per_dimension () =
  let open Lwt_result_wrap_syntax in
  let attestation_lag = 4 in
  let lags = [1; 2; 3; 4] in
  let number_of_lags = List.length lags in
  let attested_level = Raw_level_repr.of_int32_exn 100l in
  (* lag_index 0 -> lag 1 -> published_level 99 -> committee_level 99+3 = 102 *)
  let published_level = Raw_level_repr.of_int32_exn 99l in
  let committee_level = Raw_level_repr.of_int32_exn 102l in
  let delegate = pkh 1 in
  (* [record] gates on the delegate's line count at the committee level (>0 =
     in committee); the actual covered-topic count is computed later at merge. *)
  let line_count_for_level = Raw_level_repr.Map.singleton committee_level 10 in
  (* attest the ROW of slot 1 and the COL of slot 2, at lag_index 0 *)
  let att = commit ~dimension:D.Row D.empty ~lag_index:0 1 in
  let att = commit ~dimension:D.Col att ~lag_index:0 2 in
  let acc = D.Accountability.init ~number_of_slots ~number_of_lags in
  let*?@ acc =
    D.Accountability.record_number_of_attested_shards
      acc
      ~number_of_slots
      ~attestation_lag
      ~lags
      ~delegate
      ~attested_level
      att
      line_count_for_level
  in
  let level_map =
    match
      Raw_level_repr.Map.find
        published_level
        (D.Accountability.get_shard_attestations acc)
    with
    | Some m -> m
    | None -> Alcotest.fail "no entry for published level"
  in
  let row_attests slot =
    match Dal_slot_index_repr.Map.find (slot_index_of_int slot) level_map with
    | Some {row_attesters; _} ->
        Implicit_account_repr.Set.mem delegate row_attesters
    | None -> false
  in
  let col_attests slot =
    match Dal_slot_index_repr.Map.find (slot_index_of_int slot) level_map with
    | Some {col_attesters; _} ->
        Implicit_account_repr.Set.mem delegate col_attesters
    | None -> false
  in
  let* () =
    assert_equal_bool ~loc:__LOC__ "row of slot 1 recorded" true (row_attests 1)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "col of slot 1 NOT recorded"
      false
      (col_attests 1)
  in
  let* () =
    assert_equal_bool ~loc:__LOC__ "col of slot 2 recorded" true (col_attests 2)
  in
  assert_equal_bool
    ~loc:__LOC__
    "row of slot 2 NOT recorded"
    false
    (row_attests 2)

(** The split per-dimension threshold: a slot is [is_proto_attested] IFF *both*
    dimensions clear their stake threshold — the row/column attesters each carry
    at least [threshold]% of the total committee stake. Rows-only or columns-only
    must NOT flip it (the AND of design §3). This is the step-10 capability test
    and a planted-fault guard against an OR (or single-dimension) availability
    rule. *)
let test_split_threshold () =
  let open Lwt_result_wrap_syntax in
  let module A = D.Accountability in
  (* Total committee stake 100, so an [attested_stake] reads directly as a
     percentage of the committee stake. *)
  let total_stake = 100L in
  let threshold_rows = 66 and threshold_cols = 66 in
  let status ~rows ~cols =
    A.mk_status
      ~threshold_rows
      ~threshold_cols
      ~total_stake
      ~rows:
        {A.attesters = Implicit_account_repr.Set.empty; attested_stake = rows}
      ~cols:
        {A.attesters = Implicit_account_repr.Set.empty; attested_stake = cols}
  in
  let is_attested ~rows ~cols = (status ~rows ~cols).is_proto_attested in
  (* both dimensions above threshold -> available *)
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "both above threshold => available"
      true
      (is_attested ~rows:80L ~cols:80L)
  in
  (* both exactly at the (integer) threshold -> available *)
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "both at threshold => available"
      true
      (is_attested ~rows:66L ~cols:66L)
  in
  (* rows-only -> NOT available *)
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "rows only => not available"
      false
      (is_attested ~rows:100L ~cols:0L)
  in
  (* cols-only -> NOT available *)
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "cols only => not available"
      false
      (is_attested ~rows:0L ~cols:100L)
  in
  (* one dimension just below threshold -> NOT available *)
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "row below threshold => not available"
      false
      (is_attested ~rows:65L ~cols:100L)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "col below threshold => not available"
      false
      (is_attested ~rows:100L ~cols:65L)
  in
  (* a committee with no stake (total_stake = 0) is never attested *)
  let zero_total =
    A.mk_status
      ~threshold_rows
      ~threshold_cols
      ~total_stake:0L
      ~rows:{A.attesters = Implicit_account_repr.Set.empty; attested_stake = 0L}
      ~cols:{A.attesters = Implicit_account_repr.Set.empty; attested_stake = 0L}
  in
  assert_equal_bool
    ~loc:__LOC__
    "total_stake = 0 => not available"
    false
    zero_total.is_proto_attested

(** Planted-fault guard for availability-accounting.md: the tally is the
    attesters' *stake*, not their covered-line count. A single Byzantine "whale"
    of stake [σ] with [1/k <= σ < T] is assigned *every* line by the committee
    (its coverage is [min (1, k·σ) = 1]), so the old distinct-line union would
    let its lone attestation vouch the whole slot. The stake-weighted sum counts
    it at only [σ < T], so it must NOT make the slot available. This assertion
    fails under the (unsound) union rule. *)
let test_whale_cannot_forge () =
  let open Lwt_result_wrap_syntax in
  let module A = D.Accountability in
  let total_stake = 100L in
  (* T = 80%; the whale carries 20% of stake — above [1/k = 12.5%] at [k = 8], so
     it is assigned all lines, yet [20% < 80%]. *)
  let threshold_rows = 80 and threshold_cols = 80 in
  let dim attested_stake attesters = A.{attesters; attested_stake} in
  let whale = Implicit_account_repr.Set.singleton (pkh 1) in
  let whale_status =
    A.mk_status
      ~threshold_rows
      ~threshold_cols
      ~total_stake
      ~rows:(dim 20L whale)
      ~cols:(dim 20L whale)
  in
  let* () =
    assert_equal_bool
      ~loc:__LOC__
      "lone whale (all lines, 20% stake) cannot forge availability"
      false
      whale_status.is_proto_attested
  in
  (* An honest cohort carrying 80% of stake in both dimensions -> available. *)
  let honest = Implicit_account_repr.Set.of_list [pkh 2; pkh 3] in
  let honest_status =
    A.mk_status
      ~threshold_rows
      ~threshold_cols
      ~total_stake
      ~rows:(dim 80L honest)
      ~cols:(dim 80L honest)
  in
  assert_equal_bool
    ~loc:__LOC__
    "honest cohort with 80% stake makes the slot available"
    true
    honest_status.is_proto_attested

(** [stake_sum] adds up the committee stake of the attesters — each delegate
    counts at its stake, and a delegate absent from the map contributes 0
    (availability-accounting.md). Contrast the old distinct-line union, which
    credited a delegate its whole ~k·σ covered-line set. *)
let test_stake_sum () =
  let open Lwt_result_wrap_syntax in
  let assert_equal_int64 ~loc msg expected actual =
    Assert.equal
      ~loc
      Int64.equal
      msg
      (fun fmt v -> Format.fprintf fmt "%Ld" v)
      expected
      actual
  in
  let a = pkh 1 and b = pkh 2 and c = pkh 3 in
  let delegate_to_stake =
    Implicit_account_repr.Map.empty
    |> Implicit_account_repr.Map.add a 10L
    |> Implicit_account_repr.Map.add b 25L
    |> Implicit_account_repr.Map.add c 7L
  in
  let sum attesters =
    D.Accountability.stake_sum
      ~delegate_to_stake
      ~attesters:(Implicit_account_repr.Set.of_list attesters)
  in
  let* () = assert_equal_int64 ~loc:__LOC__ "a => 10" 10L (sum [a]) in
  let* () = assert_equal_int64 ~loc:__LOC__ "a,b => 35" 35L (sum [a; b]) in
  let* () = assert_equal_int64 ~loc:__LOC__ "a,b,c => 42" 42L (sum [a; b; c]) in
  (* a delegate absent from the map contributes 0 *)
  let* () =
    assert_equal_int64 ~loc:__LOC__ "unknown delegate => 0" 0L (sum [pkh 9])
  in
  assert_equal_int64 ~loc:__LOC__ "no attester => 0" 0L (sum [])

(** [pack_history]/[unpack_history] roundtrip: the doubled accountability storage
    compression (attester sets <-> per-dimension bitsets indexed by
    stake-distribution position, with the attested stake recomputed on unpack).
    Builds a history with row != col attester sets over two published levels
    (with distinct per-level total stake) and asserts
    [unpack_history (pack_history h) = h]. *)
let test_pack_unpack_roundtrip () =
  let open Lwt_result_wrap_syntax in
  let module A = D.Accountability in
  let threshold_rows = 50 and threshold_cols = 50 in
  let d0 = pkh 10 and d1 = pkh 11 and d2 = pkh 12 in
  let pub1 = Raw_level_repr.of_int32_exn 100l in
  let pub2 = Raw_level_repr.of_int32_exn 101l in
  let com1 = Raw_level_repr.of_int32_exn 110l in
  let com2 = Raw_level_repr.of_int32_exn 111l in
  let committee_level_map =
    Raw_level_repr.Map.empty
    |> Raw_level_repr.Map.add pub1 com1
    |> Raw_level_repr.Map.add pub2 com2
  in
  let ordered = [d0; d1; d2] in
  let ordered_delegates_for_level ~committee_level =
    if
      Raw_level_repr.equal committee_level com1
      || Raw_level_repr.equal committee_level com2
    then Some ordered
    else None
  in
  let stake_map l =
    List.fold_left
      (fun acc (d, w) -> Implicit_account_repr.Map.add d w acc)
      Implicit_account_repr.Map.empty
      l
  in
  (* Distinct per-level total stake, to exercise the per-committee-level
     threshold denominator. *)
  let ds1 = stake_map [(d0, 30L); (d1, 20L); (d2, 10L)] in
  let ds2 = stake_map [(d0, 40L); (d1, 30L); (d2, 10L)] in
  let total1 = 60L and total2 = 80L in
  let delegate_to_stake =
    Raw_level_repr.Map.empty
    |> Raw_level_repr.Map.add com1 ds1
    |> Raw_level_repr.Map.add com2 ds2
  in
  let total_stake =
    Raw_level_repr.Map.empty
    |> Raw_level_repr.Map.add com1 total1
    |> Raw_level_repr.Map.add com2 total2
  in
  (* Build a status whose [attested_stake] is the stake sum, so the recompute on
     unpack reproduces it exactly. *)
  let mk ds ~total ~row_attesters ~col_attesters =
    let rs = Implicit_account_repr.Set.of_list row_attesters in
    let cs = Implicit_account_repr.Set.of_list col_attesters in
    A.mk_status
      ~threshold_rows
      ~threshold_cols
      ~total_stake:total
      ~rows:
        {
          A.attesters = rs;
          attested_stake = A.stake_sum ~delegate_to_stake:ds ~attesters:rs;
        }
      ~cols:
        {
          A.attesters = cs;
          attested_stake = A.stake_sum ~delegate_to_stake:ds ~attesters:cs;
        }
  in
  let lvl1 =
    Dal_slot_index_repr.Map.empty
    |> Dal_slot_index_repr.Map.add
         (slot_index_of_int 0)
         (mk ds1 ~total:total1 ~row_attesters:[d0; d1] ~col_attesters:[d2])
    |> Dal_slot_index_repr.Map.add
         (slot_index_of_int 3)
         (mk ds1 ~total:total1 ~row_attesters:[d0] ~col_attesters:[d0; d1; d2])
  in
  let lvl2 =
    Dal_slot_index_repr.Map.empty
    |> Dal_slot_index_repr.Map.add
         (slot_index_of_int 1)
         (mk ds2 ~total:total2 ~row_attesters:[d1] ~col_attesters:[])
  in
  let history =
    Raw_level_repr.Map.empty
    |> Raw_level_repr.Map.add pub1 lvl1
    |> Raw_level_repr.Map.add pub2 lvl2
  in
  let packed =
    A.pack_history ~ordered_delegates_for_level ~committee_level_map history
  in
  let unpacked =
    A.unpack_history
      ~delegate_to_stake
      ~total_stake
      ~ordered_delegates_for_level
      ~threshold_rows
      ~threshold_cols
      ~committee_level_map
      packed
  in
  let ds_eq (x : A.dimension_status) (y : A.dimension_status) =
    Implicit_account_repr.Set.equal x.attesters y.attesters
    && Int64.equal x.attested_stake y.attested_stake
  in
  let status_eq (a : A.attestation_status) (b : A.attestation_status) =
    ds_eq a.rows b.rows && ds_eq a.cols b.cols
    && Bool.equal a.is_proto_attested b.is_proto_attested
    && Implicit_account_repr.Set.equal a.attesters b.attesters
    && Int.equal a.attested_shards b.attested_shards
    && Int.equal a.total_shards b.total_shards
  in
  let* () =
    assert_equal_int
      ~loc:__LOC__
      "same number of published levels"
      (Raw_level_repr.Map.cardinal history)
      (Raw_level_repr.Map.cardinal unpacked)
  in
  List.iter_es
    (fun (pub_level, slot_map) ->
      match Raw_level_repr.Map.find pub_level unpacked with
      | None -> Alcotest.failf "missing published level in unpacked history"
      | Some uslots ->
          let* () =
            assert_equal_int
              ~loc:__LOC__
              "same number of slots at level"
              (Dal_slot_index_repr.Map.cardinal slot_map)
              (Dal_slot_index_repr.Map.cardinal uslots)
          in
          List.iter_es
            (fun (slot_idx, status) ->
              match Dal_slot_index_repr.Map.find slot_idx uslots with
              | None -> Alcotest.failf "missing slot in unpacked history"
              | Some ustatus ->
                  assert_equal_bool
                    ~loc:__LOC__
                    "attestation_status roundtrips through pack/unpack"
                    true
                    (status_eq status ustatus))
            (Dal_slot_index_repr.Map.bindings slot_map))
    (Raw_level_repr.Map.bindings history)

(** The slot-availability bitset is decoded with its own 1-bit-per-slot decode:
    committed slots are returned verbatim per lag. The same bit pattern decoded
    with the 2-bit attestation decode would map to different slot indices, so the
    two decoders must not be conflated (HLP step 10, design §3). *)
let test_slot_availability_decode () =
  let t = D.Slot_availability.empty in
  let t = availability_commit t ~lag_index:0 1 in
  let t = availability_commit t ~lag_index:0 3 in
  let t = availability_commit t ~lag_index:2 10 in
  match availability_decode t with
  | Error _ -> Alcotest.fail "Cannot decode DAL slot availability"
  | Ok decoded ->
      assert_equal_decoded_availability
        ~loc:__LOC__
        ""
        [
          {D.Slot_availability.lag_index = 0; slot_indices = [1; 3]};
          {lag_index = 2; slot_indices = [10]};
        ]
        decoded

let tests =
  [
    Tztest.tztest "example encoding from interface" `Quick test_example_encoding;
    Tztest.tztest "empty attestations" `Quick test_empty;
    Tztest.tztest "dimension independence" `Quick test_dimension_independence;
    Tztest.tztest "decode per dimension" `Quick test_decode_per_dimension;
    Tztest.tztest
      "slot availability decode (one bitset)"
      `Quick
      test_slot_availability_decode;
    Tztest.tztest "commit is idempotent" `Quick test_commit_idempotent;
    Tztest.tztest "encoding roundtrip" `Quick test_encoding_roundtrip;
    Tztest.tztest "complex pattern" `Quick test_complex_pattern;
    Tztest.tztest "edge cases" `Quick test_edge_cases;
    Tztest.tztest "size calculation" `Quick test_size_calculation;
    Tztest.tztest "out of window failure" `Quick test_out_of_window_failure;
    Tztest.tztest
      "non-decodable attestation with correct size"
      `Quick
      test_non_decodable_correct_size;
    Tztest.tztest
      "accountability records per dimension"
      `Quick
      test_accountability_records_per_dimension;
    Tztest.tztest "split per-dimension threshold" `Quick test_split_threshold;
    Tztest.tztest
      "whale cannot forge availability (stake-weighted)"
      `Quick
      test_whale_cannot_forge;
    Tztest.tztest "stake sum" `Quick test_stake_sum;
    Tztest.tztest
      "pack/unpack history roundtrip"
      `Quick
      test_pack_unpack_roundtrip;
  ]

let () =
  Alcotest_lwt.run ~__FILE__ Protocol.name [("dal attestations repr", tests)]
  |> Lwt_main.run
