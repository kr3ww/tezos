(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let tests =
  [
    ( "Bindings",
      [
        ("Generate key pair", `Quick, Test_bindings.test_key_gen);
        ("Sign message", `Quick, Test_bindings.test_sign);
        ("Verify signature", `Quick, Test_bindings.test_verify);
        ( "Verify invalid signature",
          `Quick,
          Test_bindings.test_verify_invalid_signature );
        ("Negative slot", `Quick, Test_bindings.test_negative_slot);
        ( "Validate buffer lengths",
          `Quick,
          Test_bindings.test_invalid_buffer_lengths );
        ( "Any well-sized buffer decodes",
          `Quick,
          Test_bindings.test_any_well_sized_buffer_decodes );
        ("Aggregate round-trip", `Slow, Test_bindings.test_aggregate_round_trip);
        ( "Aggregate recursive disjoint",
          `Slow,
          Test_bindings.test_aggregate_recursive_disjoint );
        ( "Aggregate recursive mixed",
          `Slow,
          Test_bindings.test_aggregate_recursive_mixed );
        ( "Aggregate recursive overlapping",
          `Slow,
          Test_bindings.test_aggregate_recursive_overlapping );
        ( "Claims report the aggregated pairs",
          `Slow,
          Test_bindings.test_claims_report_the_aggregated_pairs );
        ( "Disjoint aggregates claim disjoint sets",
          `Slow,
          Test_bindings.test_disjoint_aggregates_claim_disjoint_sets );
        ( "Aggregated proof tampered bytes",
          `Slow,
          Test_bindings.test_aggregated_proof_tampered_bytes );
        ( "Aggregate intra-raw dedup",
          `Slow,
          Test_bindings.test_aggregate_intra_raw_dedup );
        ( "Claims are canonically ordered",
          `Slow,
          Test_bindings.test_claims_are_canonically_ordered );
        ("Aggregate opt paths", `Slow, Test_bindings.test_aggregate_opt_paths);
        ( "Aggregate empty input",
          `Slow,
          Test_bindings.test_aggregate_empty_input );
        ( "Claims detect a modified expectation",
          `Slow,
          Test_bindings.test_claims_detect_a_modified_expectation );
      ] );
  ]

let () = Alcotest_lwt.run ~__FILE__ "leanVM FFI" tests |> Lwt_main.run
