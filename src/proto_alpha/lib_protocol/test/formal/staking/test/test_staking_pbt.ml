(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Stateful conformance tests — model vs live [proto_alpha] via the
    [ValidationMachine].

    Component:  Protocol (staking) / formal conformance
    Invocation:
      dune exec \
        src/proto_alpha/lib_protocol/test/formal/staking/test/\
test_staking_pbt.exe

    Every suite in this file is a conformance test (model vs live
    [lib_protocol]):

    - [staking_validation_conformance] — 200 × 15 steps, uniform
      generator.  After every step the three projections are checked
      against the concrete block: [stk_self_stake = own_frozen(baker)],
      [stk_staked_frozen = external_staked_frozen(baker)],
      [stk_total_shares = staking_denominator(baker)].
    - [staking_differential_biased] — 100 × 15 steps, boundary-biased
      generator (prefers [minimal_stake_mutez], dust, exact-redemption,
      TickCycle-dense).
    - [staking_differential_fixed_*] — ten hand-crafted scenarios run
      through [ValidationMachine.run].

    The model-only liveness case ([sym_no_crash]) lives in
    [model_checks/test_staking_sym_liveness.ml] since it does not call
    [lib_protocol]; see ../CONFORMANCE_POLICY.md.

    Measured wall-clock (M2 Pro): 200 tests ≈ 19s total.  Cap at 200 to
    stay comfortably under a 60s CI budget.  Each test: ~setup cycles +
    15 steps with possible TickCycles (12 blocks each,
    blocks_per_cycle=12).

    Generator guard: baker self-stake kept ≥ minimal_stake_mutez (6 000
    tez) at all times so TickCycle never triggers an empty baking
    distribution. *)

open Staking_machine
open Staking_generator
module Differential = Staking_differential

(** Bridge Lwt+result into a QCheck2 bool result. *)
let extract_qcheck_tzresult p =
  match Lwt_main.run p with
  | Ok () -> true
  | Error err ->
      QCheck2.Test.fail_reportf
        "tzresult Error: %a"
        Error_monad.pp_print_trace
        err

(* =========================================================================
   Suite 1 — ValidationMachine conformance (200 × 15 steps, uniform gen)
   ========================================================================= *)

(** Generator: produce (specs, steps) using the symbolic initial state.
    Steps generated with dummy env (params only); replayed with real block env.
    [Denounce m] encodes an absolute cycle m, so the generator sigma must
    start at the same cycle as the concrete block produced by [build]:
    [C_init = delegate_parameters_activation_delay + 1]. *)
let gen_validation =
  let open QCheck2.Gen in
  let* specs = gen_specs in
  let env0 = make_sym_env () in
  let sigma0 = init_sigma specs in
  let concrete_init_cycle =
    StakingModel.Cycle.of_int
      (test_constants.delegate_parameters_activation_delay + 1)
  in
  (* Stage A+C (2026-04-30): cycle is now passed to [gen_steps] explicitly
     (was [sigma.stk_cycle]). *)
  let+ steps = gen_steps env0 concrete_init_cycle sigma0 15 in
  (specs, steps)

let test_validation_conformance =
  QCheck2.Test.make
    ~name:"staking_validation_conformance"
    ~count:200
    ~print:(fun (specs, steps) ->
      Format.asprintf
        "baker=%d staker=%d steps=%a"
        specs.baker_self_stake
        specs.staker_amount
        pp_scenario
        steps)
    gen_validation
    (fun (specs, steps) ->
      extract_qcheck_tzresult
        (let open Lwt_result_syntax in
         let* blk0, sigma0, env = build specs in
         let* _ = ValidationMachine.run env steps (blk0, sigma0) in
         return ()))

(* =========================================================================
   Suite 2 — Boundary-biased conformance (100 × 15 steps)
   ========================================================================= *)

(** Same lockstep check as [test_validation_conformance] but the
    generator prefers boundary values ([minimal_stake_mutez], dust
    amounts, exact-redemption) and TickCycle-dense sequences.  Smaller
    count (100) because boundary generators exit early more often (fewer
    draws yield valid steps). *)
let gen_differential_validation =
  let open QCheck2.Gen in
  let* specs = gen_specs in
  let env0 = make_sym_env () in
  let sigma0 = init_sigma specs in
  let concrete_init_cycle =
    StakingModel.Cycle.of_int
      (test_constants.delegate_parameters_activation_delay + 1)
  in
  (* Stage A+C (2026-04-30): cycle threaded explicitly. *)
  let+ steps =
    Differential.gen_differential_steps env0 concrete_init_cycle sigma0 15
  in
  (specs, steps)

let test_differential_biased =
  QCheck2.Test.make
    ~name:"staking_differential_biased"
    ~count:100
    ~print:(fun (specs, steps) ->
      Format.asprintf
        "baker=%d staker=%d steps=%a"
        specs.baker_self_stake
        specs.staker_amount
        pp_scenario
        steps)
    gen_differential_validation
    (fun (specs, steps) ->
      extract_qcheck_tzresult
        (let open Lwt_result_syntax in
         let* blk0, sigma0, env = build specs in
         let* _ = ValidationMachine.run env steps (blk0, sigma0) in
         return ()))

(* =========================================================================
   Suite 3 — Fixed hand-crafted conformance scenarios
   ========================================================================= *)

(** Run a single fixed scenario through the ValidationMachine with the
    canonical [gen_specs] median values.  Any projection mismatch triggers
    a QCheck fail via [check_projection]. *)
let run_fixed_scenario (name, build_scenario) =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 500_000_000; staker_amount = 200_000_000} in
  let* blk0, n0, env = build specs in
  let steps = build_scenario env n0 in
  if steps = [] then (
    Format.eprintf "scenario %s: empty step list (skipped)@." name ;
    return ())
  else
    let* _ = ValidationMachine.run env steps (blk0, n0) in
    return ()

(** One QCheck test per named scenario — surfaces failures with clear labels. *)
let test_differential_fixed_for (name, build_scenario) =
  QCheck2.Test.make
    ~name:("staking_differential_fixed_" ^ name)
    ~count:1
    ~print:(fun () -> name)
    (QCheck2.Gen.return ())
    (fun () ->
      extract_qcheck_tzresult (run_fixed_scenario (name, build_scenario)))

(* =========================================================================
   Runner
   ========================================================================= *)

let () =
  let core_tests =
    List.map
      QCheck_alcotest.to_alcotest
      [test_validation_conformance; test_differential_biased]
  in
  let scenario_tests =
    List.map
      (fun s -> QCheck_alcotest.to_alcotest (test_differential_fixed_for s))
      Differential.all_scenarios
  in
  Alcotest.run "staking-pbt" [("staking", core_tests @ scenario_tests)]
