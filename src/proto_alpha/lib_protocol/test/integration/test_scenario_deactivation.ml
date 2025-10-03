(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* Copyright (c) 2024 Nomadic Labs, <contact@nomadic-labs.com>               *)
(*                                                                           *)
(*****************************************************************************)

(** Testing
    -------
    Component:    Protocol, Consensus, Deactivation
    Invocation:   dune exec src/proto_alpha/lib_protocol/test/integration/main.exe \
                   -- --file test_scenario_deactivation.ml
    Subject:      Test deactivation in the protocol.
*)

open State_account
open Tez_helpers.Ez_tez
open Scenario

let check_is_active ~loc src_name =
  let open Lwt_result_syntax in
  exec_unit @@ fun (block, state) ->
  let src = State.find_account src_name state in
  let* b = Context.Delegate.deactivated (B block) src.pkh in
  Assert.is_true ~loc (not b)

let check_is_not_active ~loc src_name =
  let open Lwt_result_syntax in
  exec_unit @@ fun (block, state) ->
  let src = State.find_account src_name state in
  let* b = Context.Delegate.deactivated (B block) src.pkh in
  Assert.is_true ~loc b

let check_rights_aux ~loc ~expect_rights src_name =
  exec_unit @@ fun (block, state) ->
  let src = State.find_account src_name state in
  let current_cycle = Block.current_cycle block in
  let rights =
    CycleMap.find current_cycle src.frozen_rights
    |> Option.value ~default:Tez.zero
  in
  if expect_rights then Assert.not_equal_tez ~loc Tez.zero rights
  else Assert.equal_tez ~loc Tez.zero rights

let check_no_rights = check_rights_aux ~expect_rights:false

let check_has_rights = check_rights_aux ~expect_rights:true

let check_cannot_bake_next_block ~loc src_name =
  assert_failure
    ~expected_error:(fun (_, state) errs ->
      let src = State.find_account src_name state in
      Error_helpers.expect_no_slots_found_for ~loc ~pkh:src.pkh errs)
    (next_block_with_baker src_name)

let check_can_bake_next_block ~loc src_name =
  assert_success ~loc (next_block_with_baker src_name)

let with_full_balance_mutez names_and_balances =
  List.map
    (fun (name, balance) ->
      {name; algo = None; full_balance_mutez = Some balance})
    names_and_balances

type init = {
  scenario_init : (unit, Scenario_base.t) scenarios;
  constants : constants;
  expected_tolerated_inactivity_period : int;
  delegate : string * Tez.t;
  baker : string * Tez.t;
}

let init_with_various_delegate_portion =
  let constants, constants_name = default_constants () in
  let threshold_thousandth = constants.tolerated_inactivity_period_threshold in
  [
    ( "high power",
      (threshold_thousandth + 1, constants.tolerated_inactivity_period_low) );
    ( "power exactly at tolerated inactivity period threshold",
      (threshold_thousandth, constants.tolerated_inactivity_period_high) );
    ( "low power",
      (threshold_thousandth - 1, constants.tolerated_inactivity_period_high) );
    ("very high power", (500, constants.tolerated_inactivity_period_low));
  ]
  |> List.map
       (fun
         (tag, (delegate_share_thousandth, expected_tolerated_inactivity_period))
       ->
         assert (delegate_share_thousandth > 0) ;
         let thousandth_of_total_mutez =
           (* Largely enough to exceed [minimal_stake] and [minimal_frozen_stake]. *)
           1_000_000_000_000L
         in
         let delegate_full_balance_mutez =
           Int64.(
             mul (of_int delegate_share_thousandth) thousandth_of_total_mutez)
         in
         let baker_full_balance_mutez =
           Int64.(
             sub
               (mul 1000L thousandth_of_total_mutez)
               delegate_full_balance_mutez)
         in
         let delegates_with_spec =
           with_full_balance_mutez
             [
               ("delegate", delegate_full_balance_mutez);
               ("baker", baker_full_balance_mutez);
             ]
         in
         let delegate_initial_balance =
           Tez.of_mutez delegate_full_balance_mutez
         in
         let baker_initial_balance = Tez.of_mutez baker_full_balance_mutez in
         let scenario_init =
           Tag tag
           --> log
                 ~level:Report
                 "Init: delegate with %s\n\
                  delegate full balance = %atz (%d/1000 of total)\n\
                  baker full balance = %atz (%d/1000 of total)\n\
                  Expected tolerated inactivity period = %d cycle(s)"
                 tag
                 Tez.pp
                 delegate_initial_balance
                 delegate_share_thousandth
                 Tez.pp
                 baker_initial_balance
                 (1000 - delegate_share_thousandth)
                 expected_tolerated_inactivity_period
           --> start_with ~constants_name constants
           --> begin_test ~delegates_with_spec []
         in
         {
           scenario_init;
           constants;
           expected_tolerated_inactivity_period;
           delegate = ("delegate", delegate_initial_balance);
           baker = ("baker", baker_initial_balance);
         })

(** Test that a delegate gets deactivated after a set period of time
    if it is not baking.

    Test that the frozen funds stay frozen, and the delegate can still
    issue staking operations without reactivating. *)
let test_simple_scenario =
  init_with_various_delegate_portion
  |> fold
     @@
     fun {
           scenario_init;
           constants;
           expected_tolerated_inactivity_period;
           delegate = delegate, delegate_initial_balance;
           baker = baker, baker_initial_balance;
         }
       ->
     let init_staked =
       Account.bootstrap_initial_staked_balance
         ~constants
         ~initial_full_balance:delegate_initial_balance
     in
     scenario_init
     --> check_balance_field delegate `Staked init_staked
     --> set_baker baker
     --> wait_n_cycles
           ((* at activation, accounts have a low tolerance grace period  *)
            constants.consensus_rights_delay
          + expected_tolerated_inactivity_period)
     --> check_balance_field delegate `Staked init_staked
     --> check_balance_field baker `Total baker_initial_balance
     --> check_is_active ~loc:__LOC__ delegate
     --> next_cycle
     --> check_is_not_active ~loc:__LOC__ delegate
     --> check_balance_field delegate `Staked init_staked
     --> check_balance_field delegate `Unstaked_frozen_total Tez.zero
     --> unstake delegate All
     --> wait_n_cycles_f Test_scenario_stake.unstake_wait
     --> finalize_unstake delegate
     --> check_balance_field delegate `Unstaked_finalizable Tez.zero
     --> check_balance_field delegate `Staked Tez.zero
     --> check_balance_field delegate `Liquid delegate_initial_balance
     --> check_is_not_active ~loc:__LOC__ delegate
     --> stake delegate Half --> next_cycle
     --> check_is_not_active ~loc:__LOC__ delegate
     --> check_balance_field baker `Total baker_initial_balance

(** Test that a delegate can be deactivated by setting its frozen funds to 0.
    Test that a delegate can be activated while having no rights.
    Test that a delegate can be deactivated while having rights, and test that it can
    still bake while deactivated, hence reactivating *)
let test_baking_deactivation =
  init_with_various_delegate_portion
  |> fold
     @@
     fun {
           scenario_init;
           constants;
           expected_tolerated_inactivity_period = _;
           delegate = delegate, delegate_initial_balance;
           baker = baker, _baker_initial_balance;
         }
       ->
     scenario_init --> unstake delegate All
     --> wait_n_cycles
           ((* at activation, accounts have a low tolerance grace period  *)
            constants.consensus_rights_delay
          + constants.tolerated_inactivity_period_low)
     --> check_is_active ~loc:__LOC__ delegate
     --> next_cycle
     --> check_is_not_active ~loc:__LOC__ delegate
     (* Reactivate and wait for rights *)
     --> stake
           delegate
           (Amount
              (Account.bootstrap_initial_staked_balance
                 ~constants
                 ~initial_full_balance:delegate_initial_balance))
     --> (Tag "Reactivate in next block" --> Empty
         |+ Tag "Reactivate in next cycle"
            --> exec bake_until_dawn_of_next_cycle
         |+ Tag "Reactivate in last block"
            --> exec bake_until_next_cycle_end_but_one)
     --> set_delegate delegate (Some delegate)
     (* No rights yet, but active *)
     --> check_cannot_bake_next_block ~loc:__LOC__ delegate
     --> check_is_active ~loc:__LOC__ delegate
     --> wait_n_cycles_f (fun (_, state) ->
             state.State.constants.consensus_rights_delay + 1)
     --> check_is_active ~loc:__LOC__ delegate
     --> next_block_with_baker delegate
     (* Get deactivated by doing nothing *)
     --> set_baker baker
     --> wait_tolerated_inactivity_period delegate
     --> check_is_active ~loc:__LOC__ delegate
     --> next_cycle
     --> check_is_not_active ~loc:__LOC__ delegate
     (* The delegate still has enough rights to bake... *)
     --> check_has_rights ~loc:__LOC__ delegate
     --> next_block_with_baker delegate
     --> check_is_active ~loc:__LOC__ delegate

let test_deactivation_timing =
  let staked_balance_no_change =
    check_balance_field "delegate" `Staked (Tez.of_mutez 200_000_000_000L)
  in
  init_constants ()
  --> begin_test ["delegate"; "baker"]
  --> staked_balance_no_change
  --> (Tag "Delegate is never active" --> set_baker "baker"
       --> wait_n_cycles_f (fun (_, state) ->
               (* at activation, accounts have a low tolerance grace period  *)
               state.State.constants.consensus_rights_delay
               + state.State.constants.tolerated_inactivity_period_low)
      |+ Tag "Delegate is active for a few cycles" --> set_baker "delegate"
         --> wait_n_cycles_f (fun (_, state) ->
                 state.State.constants.consensus_rights_delay + 1)
         --> set_baker "baker"
         --> wait_tolerated_inactivity_period "delegate")
  --> exec bake_until_next_cycle_end_but_one
  --> check_is_active ~loc:__LOC__ "delegate"
  --> staked_balance_no_change --> next_block
  (* delegate is deactivated at the end of the cycle but it has rights *)
  --> check_is_not_active ~loc:__LOC__ "delegate"
  --> check_has_rights ~loc:__LOC__ "delegate"
  --> staked_balance_no_change
  (* delegate is removed from the committee after
     [consensus_rights_delay] cycles *)
  --> wait_n_cycles_f (fun (_, state) ->
          state.State.constants.consensus_rights_delay)
  --> check_is_not_active ~loc:__LOC__ "delegate"
  --> check_has_rights ~loc:__LOC__ "delegate"
  --> check_can_bake_next_block ~loc:__LOC__ "delegate"
  --> next_cycle
  --> check_cannot_bake_next_block ~loc:__LOC__ "delegate"
  (* delegate is still deactivated but it also has no rights *)
  --> check_is_not_active ~loc:__LOC__ "delegate"
  --> check_no_rights ~loc:__LOC__ "delegate"
  --> staked_balance_no_change
  (* reactivate and wait for rights *)
  --> (Tag "Reactivate in next block" --> Empty
      |+ Tag "Reactivate in next cycle" --> exec bake_until_dawn_of_next_cycle
      |+ Tag "Reactivate in last block"
         --> exec bake_until_next_cycle_end_but_one)
  --> set_delegate "delegate" (Some "delegate")
  (* delegate has no rights yet, but it is active *)
  --> check_is_active ~loc:__LOC__ "delegate"
  --> check_no_rights ~loc:__LOC__ "delegate"
  --> staked_balance_no_change
  --> check_cannot_bake_next_block ~loc:__LOC__ "delegate"
  --> wait_n_cycles_f (fun (_, state) ->
          state.State.constants.consensus_rights_delay + 1)
  (* delegate has rights and it is active *)
  --> check_is_active ~loc:__LOC__ "delegate"
  --> check_has_rights ~loc:__LOC__ "delegate"
  --> staked_balance_no_change
  --> next_block_with_baker "delegate"

let tests =
  tests_of_scenarios
    [
      ("Test simple deactivation scenario", test_simple_scenario);
      ( "Test deactivation and reactivation scenarios with baking",
        test_baking_deactivation );
      ("Test deactivation timing", test_deactivation_timing);
    ]

let () =
  register_tests ~__FILE__ ~tags:["protocol"; "scenario"; "deactivation"] tests
