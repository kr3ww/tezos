(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

let tests =
  [
    ( "ML-DSA-44",
      [
        ("Generate key pair", `Quick, Test_bindings.test_generate_key_pair);
        ("Sign message", `Quick, Test_bindings.test_sign);
        ("Verify signature", `Quick, Test_bindings.test_verify);
        ( "Verify invalid signature",
          `Quick,
          Test_bindings.test_verify_invalid_signature );
        ( "Validate buffer lengths",
          `Quick,
          Test_bindings.test_invalid_buffer_lengths );
      ] );
    ( "ML-KEM-768",
      [
        ("Sizes and round trip", `Quick, Test_ml_kem.test_sizes_and_round_trip);
        ( "Validate buffer lengths",
          `Quick,
          Test_ml_kem.test_invalid_buffer_lengths );
        ("NIST ACVP vectors", `Quick, Test_ml_kem.test_nist_vectors);
      ] );
  ]

let () = Alcotest_lwt.run ~__FILE__ "libcrux" tests |> Lwt_main.run
