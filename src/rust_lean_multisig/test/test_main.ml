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
        ("Verify invalid slot", `Quick, Test_bindings.test_verify_invalid_slot);
        ("Negative slot", `Quick, Test_bindings.test_negative_slot);
        ( "Validate buffer lengths",
          `Quick,
          Test_bindings.test_invalid_buffer_lengths );
        ( "Reject non-canonical encoding",
          `Quick,
          Test_bindings.test_non_canonical_encoding );
      ] );
  ]

let () = Alcotest_lwt.run ~__FILE__ "leanMultisig FFI" tests |> Lwt_main.run
