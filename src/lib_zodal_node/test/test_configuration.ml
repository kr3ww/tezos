(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    lib_zodal_node — configuration profiles
   Invocation:   dune exec src/lib_zodal_node/test/main.exe
   Subject:      the [Bootstrap]/[Controller] profile variant: its predicates
                 ([is_bootstrap], [controller_profile]) and that a configuration
                 round-trips through its JSON encoding for both modes. *)

let config_with profile = Configuration.{default with profile}

let roundtrip config =
  let json = Data_encoding.Json.construct Configuration.encoding config in
  Data_encoding.Json.destruct Configuration.encoding json

(* A bootstrap node reports [is_bootstrap], and [controller_profile] degrades to
   the empty profile (no operator/observer slot, no attester). *)
let test_bootstrap_predicates () =
  let config = config_with Configuration.Bootstrap in
  Alcotest.(check bool)
    "bootstrap config is_bootstrap"
    true
    (Configuration.is_bootstrap config) ;
  Alcotest.(check bool)
    "bootstrap controller_profile is empty"
    true
    (Controller_profiles.is_empty (Configuration.controller_profile config))

(* A controller node — even with the empty controller profile — is not a
   bootstrap node anymore (no more "empty profile = bootstrap"). *)
let test_controller_predicates () =
  let profile =
    Configuration.profile_of_lists ~attesters:[] ~operators:[1] ~observers:[]
  in
  let config = config_with (Configuration.Controller profile) in
  Alcotest.(check bool)
    "controller config is not is_bootstrap"
    false
    (Configuration.is_bootstrap config) ;
  Alcotest.(check (list int))
    "controller_profile keeps the operator slot"
    [1]
    (Controller_profiles.get_all_slot_indexes
       (Configuration.controller_profile config))

(* The empty controller profile is distinct from bootstrap. *)
let test_empty_controller_is_not_bootstrap () =
  let config =
    config_with (Configuration.Controller Controller_profiles.empty)
  in
  Alcotest.(check bool)
    "empty controller is not is_bootstrap"
    false
    (Configuration.is_bootstrap config)

let test_roundtrip_bootstrap () =
  let config = config_with Configuration.Bootstrap in
  Alcotest.(check bool)
    "bootstrap config survives encoding round-trip"
    true
    (Configuration.is_bootstrap (roundtrip config))

let test_roundtrip_controller () =
  let profile =
    Configuration.profile_of_lists
      ~attesters:[]
      ~operators:[0; 2]
      ~observers:[3]
  in
  let config = config_with (Configuration.Controller profile) in
  let config' = roundtrip config in
  Alcotest.(check bool)
    "controller config round-trips as a controller"
    false
    (Configuration.is_bootstrap config') ;
  Alcotest.(check (list int))
    "controller round-trip keeps its slots"
    [0; 2; 3]
    (List.sort
       compare
       (Controller_profiles.get_all_slot_indexes
          (Configuration.controller_profile config')))

(* The optional [metrics_addr] survives the JSON round-trip, both when set and
   when left unset (the default). *)
let test_roundtrip_metrics_addr () =
  let addr = P2p_point.Id.of_string_exn ~default_port:11733 "127.0.0.1" in
  let config = Configuration.{default with metrics_addr = Some addr} in
  Alcotest.(check bool)
    "set metrics_addr round-trips"
    true
    (Option.equal
       P2p_point.Id.equal
       (Some addr)
       (roundtrip config).metrics_addr) ;
  Alcotest.(check bool)
    "unset metrics_addr round-trips"
    true
    (Option.is_none (roundtrip Configuration.default).metrics_addr)

let () =
  Alcotest.run
    ~__FILE__
    "ZODA DAL node configuration"
    [
      ( "profile",
        [
          Alcotest.test_case
            "bootstrap predicates"
            `Quick
            test_bootstrap_predicates;
          Alcotest.test_case
            "controller predicates"
            `Quick
            test_controller_predicates;
          Alcotest.test_case
            "empty controller is not bootstrap"
            `Quick
            test_empty_controller_is_not_bootstrap;
          Alcotest.test_case
            "bootstrap round-trip"
            `Quick
            test_roundtrip_bootstrap;
          Alcotest.test_case
            "controller round-trip"
            `Quick
            test_roundtrip_controller;
          Alcotest.test_case
            "metrics_addr round-trip"
            `Quick
            test_roundtrip_metrics_addr;
        ] );
    ]
