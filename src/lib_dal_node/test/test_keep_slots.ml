(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* Testing
   -------
   Component:    Dal node --keep-slots option
   Invocation:   dune exec src/lib_dal_node/test/main.exe \
                  -- --file test_keep_slots.ml
   Subject:      Unit tests for the controller-profile [is_operator_slot]
                 helper, the [keep_slots] configuration field and its
                 round-trip through the configuration file.
*)

module Controller_profiles = Tezos_dal_node_services.Controller_profiles

let () =
  Test.register
    ~__FILE__
    ~title:"controller_profiles: is_operator_slot on empty profile"
    ~tags:["dal"; "keep_slots"]
  @@ fun () ->
  let profile = Controller_profiles.empty in
  if Controller_profiles.is_operator_slot 0 profile then
    Test.fail "empty profile should not have any operator slot" ;
  unit

let () =
  Test.register
    ~__FILE__
    ~title:"controller_profiles: is_operator_slot detects operator indices"
    ~tags:["dal"; "keep_slots"]
  @@ fun () ->
  let profile = Controller_profiles.make ~operators:[0; 3; 7] () in
  List.iter
    (fun i ->
      if not (Controller_profiles.is_operator_slot i profile) then
        Test.fail "slot %d should be detected as an operator slot" i)
    [0; 3; 7] ;
  List.iter
    (fun i ->
      if Controller_profiles.is_operator_slot i profile then
        Test.fail "slot %d should not be detected as an operator slot" i)
    [1; 2; 4; 5; 6; 8] ;
  unit

let () =
  Test.register
    ~__FILE__
    ~title:
      "controller_profiles: is_operator_slot is false on observer-only profiles"
    ~tags:["dal"; "keep_slots"]
  @@ fun () ->
  let observer_only = Controller_profiles.make ~observers:[0; 1; 2] () in
  List.iter
    (fun i ->
      if Controller_profiles.is_operator_slot i observer_only then
        Test.fail "observer slot %d should not match is_operator_slot" i)
    [0; 1; 2] ;
  unit

let () =
  Test.register
    ~__FILE__
    ~title:"configuration_file: default keep_slots is false"
    ~tags:["dal"; "keep_slots"; "config"]
  @@ fun () ->
  if Configuration_file.default.keep_slots then
    Test.fail "default value of keep_slots should be false" ;
  unit

(* Write [config] to a fresh data directory, reload it, and call [check] on
   the reloaded value. Fails the test if save or load fail. *)
let with_round_trip ~title (config : Configuration_file.t)
    (check : Configuration_file.t -> unit) =
  let open Lwt_syntax in
  let data_dir = Tezt.Temp.dir title in
  let config = {config with data_dir} in
  let config_file = Configuration_file.default_config_file data_dir in
  let* save_res =
    Configuration_file.save ~allow_overwrite:true ~config_file config
  in
  (match save_res with
  | Ok () -> ()
  | Error err ->
      Test.fail "saving configuration failed: %a" Error_monad.pp_print_trace err) ;
  let* load_res = Configuration_file.load ~config_file () in
  (match load_res with
  | Ok loaded -> check loaded
  | Error err ->
      Test.fail
        "loading configuration failed: %a"
        Error_monad.pp_print_trace
        err) ;
  unit

let () =
  Test.register
    ~__FILE__
    ~title:"configuration_file: keep_slots = true round-trips via save/load"
    ~tags:["dal"; "keep_slots"; "config"]
  @@ fun () ->
  with_round_trip
    ~title:"keep_slots_true"
    {Configuration_file.default with keep_slots = true}
    (fun loaded ->
      if not loaded.keep_slots then
        Test.fail "keep_slots should remain true after save/load round-trip")

let () =
  Test.register
    ~__FILE__
    ~title:"configuration_file: keep_slots = false round-trips via save/load"
    ~tags:["dal"; "keep_slots"; "config"]
  @@ fun () ->
  with_round_trip
    ~title:"keep_slots_false"
    Configuration_file.default
    (fun loaded ->
      if loaded.keep_slots then
        Test.fail "keep_slots should remain false after save/load round-trip")
