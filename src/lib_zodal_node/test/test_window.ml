(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    lib_zodal_node — retention windows
   Invocation:   dune exec src/lib_zodal_node/test/main.exe
   Subject:      the profile-aware retention tiers (steps 14-15): the slot-cache
                 hot window is the short dissemination window, and the
                 refutation-serving data (payloads, skip-list cells) is kept for
                 [2 * refutation_game_period] only by an operator with a known
                 period, and for the flat [line_retention_period] otherwise. *)

(* Mirror of the private [Window] constants (a unit test cannot read them). *)
let validation_slack = 4

let line_retention_period = 150

let attestation_lag = 5

let check_levels name expected actual =
  Alcotest.(check int) name expected (Int32.to_int actual)

let attested_data ~has_operator ~refutation_game_period =
  Window.attested_data_retention
    ~attestation_lag
    ~has_operator
    ~refutation_game_period

(* The RAM slot-cache is the short hot-cache window (= publication_bundle_retention). *)
let test_slot_cache_is_hot_window () =
  check_levels
    "slot cache retention is the dissemination window"
    (attestation_lag + validation_slack)
    (Window.slot_cache_retention ~attestation_lag)

(* An operator with a known refutation period keeps refutation-serving data for
   twice it (slack), well past the flat floor. *)
let test_operator_keeps_refutation_window () =
  let period = 1000 in
  check_levels
    "operator retains 2 * refutation_game_period"
    (2 * period)
    (attested_data ~has_operator:true ~refutation_game_period:(Some period))

(* A non-operator keeps only the flat line-retention floor, even with a period. *)
let test_non_operator_flat_floor () =
  check_levels
    "non-operator retains the flat floor"
    line_retention_period
    (attested_data ~has_operator:false ~refutation_game_period:(Some 1000))

(* An operator whose smart-rollup constants were unreadable falls back to the flat
   floor rather than under-retaining. *)
let test_operator_no_period_fallback () =
  check_levels
    "operator with no period falls back to the flat floor"
    line_retention_period
    (attested_data ~has_operator:true ~refutation_game_period:None)

(* The operator window never drops below the attestation window even for a tiny
   period (the clamp). *)
let test_operator_clamped_to_attestation_window () =
  check_levels
    "tiny period is clamped up to the attestation window"
    (attestation_lag + validation_slack)
    (attested_data ~has_operator:true ~refutation_game_period:(Some 1))

let () =
  Alcotest.run
    ~__FILE__
    "ZODA DAL node retention windows"
    [
      ( "retention",
        [
          Alcotest.test_case
            "slot cache is the hot window"
            `Quick
            test_slot_cache_is_hot_window;
          Alcotest.test_case
            "operator keeps the refutation window"
            `Quick
            test_operator_keeps_refutation_window;
          Alcotest.test_case
            "non-operator uses the flat floor"
            `Quick
            test_non_operator_flat_floor;
          Alcotest.test_case
            "operator without a period falls back"
            `Quick
            test_operator_no_period_fallback;
          Alcotest.test_case
            "operator window clamped to attestation window"
            `Quick
            test_operator_clamped_to_attestation_window;
        ] );
    ]
