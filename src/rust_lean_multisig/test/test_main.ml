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
        ( "Reject non-canonical encoding",
          `Quick,
          Test_bindings.test_non_canonical_encoding );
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
        ( "Verify aggregate wrong message",
          `Slow,
          Test_bindings.test_verify_aggregate_wrong_message );
        ( "Verify aggregate wrong pubkeys",
          `Slow,
          Test_bindings.test_verify_aggregate_wrong_pubkeys );
        ( "Aggregated proof tampered bytes",
          `Slow,
          Test_bindings.test_aggregated_proof_tampered_bytes );
        ( "Aggregate intra-raw dedup",
          `Slow,
          Test_bindings.test_aggregate_intra_raw_dedup );
        ( "Verify aggregate unsorted pairs",
          `Slow,
          Test_bindings.test_verify_aggregate_unsorted_pairs );
        ( "Sort pairs matches aggregate",
          `Slow,
          Test_bindings.test_sort_pairs_matches_aggregate );
        ("Sort pairs dedup", `Quick, Test_bindings.test_sort_pairs_dedup);
        ("Bytecode hash stable", `Quick, Test_bindings.test_bytecode_hash_stable);
        ( "Bytecode hash matches golden",
          `Quick,
          Test_bindings.test_bytecode_hash_matches_golden );
        ("Aggregate opt paths", `Slow, Test_bindings.test_aggregate_opt_paths);
        ( "Aggregate empty input",
          `Slow,
          Test_bindings.test_aggregate_empty_input );
        ( "Verify aggregate pair list modifications",
          `Slow,
          Test_bindings.test_verify_aggregate_pair_list_modifications );
      ] );
  ]

let () = Alcotest_lwt.run ~__FILE__ "leanMultisig FFI" tests |> Lwt_main.run
