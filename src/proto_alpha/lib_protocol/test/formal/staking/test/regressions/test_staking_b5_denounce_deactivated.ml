(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Mandate B.5 / S14 — Denounce on a deactivated baker.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md Tier 4 §S14; COVERAGE_INSTRUCTIONS.md
                §B.5; JOURNAL §22–24 (Denounce spec↔proto alignment).
    Status:     Expected RED (i.e., the run must error).  The test
                asserts the scenario does NOT complete Ok — both model
                Guard 4 (stk_deactivated → None) and proto's inability
                to construct fork-blocks for a deactivated baker must
                reject the second Denounce.

    What this pins.  A baker that auto-deactivates after
    [tolerable_inactivity_period] cycles of silence (Finding 4f path:
    Denounce → forbid → silence → auto-deactivate) has zero baking
    rights at the subsequent fork-block level; proto refuses the
    Op.double_baking; model's [do_denounce] returns None via Guard 4.

    If this test ever goes GREEN it means either:
    - (a) the model's Guard 4 was silently lifted (spec drift), or
    - (b) proto's deactivated-baker denouncing path changed (proto
          started accepting evidence against a deactivated baker, or
          the baker stopped auto-deactivating).
    Either requires investigation. *)

open Staking_machine

(** Scenario: first Denounce forbids baker → silence deactivates →
    second Denounce must be refused.

    Cycle arithmetic under [test_constants] (d=4, r=2,
    tolerable_inactivity=2).  The first Denounce is at the current
    cycle; [tolerable_inactivity = 2] extra TickCycles of forbid-
    induced silence trip auto-deactivation.  The second Denounce then
    tries at a later cycle and hits both Guard 4 (model) and proto's
    no-rights error (concrete). *)
let scenario _env _sigma =
  [
    (* Drop to safe-minimum + warm up snapshots. *)
    SelfUnstake 1_000_000;
    TickCycle;
    TickCycle;
    TickCycle;
    (* First Denounce — succeeds, forbids baker. *)
    Denounce 5;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    (* silence ≥ tolerable_inactivity; baker auto-deactivates *)
    (* Attempt to Denounce the now-deactivated baker: must fail. *)
    Denounce 10;
  ]

let run_b5 () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  let* blk0, sigma0, env = build specs in
  let steps = scenario env sigma0 in
  let* _ = ValidationMachine.run env steps (blk0, sigma0) in
  return ()

let tc_b5_denounce_deactivated () =
  let ok_result =
    try match Lwt_main.run (run_b5 ()) with Ok () -> true | Error _ -> false
    with _exn -> false
  in
  if ok_result then
    Alcotest.fail
      "B.5 Denounce-on-deactivated: scenario completed Ok.  Either Guard 4 in \
       do_denounce was silently lifted or proto now accepts Denounce against a \
       deactivated baker.  Investigate before marking the Finding resolved."

let () =
  Alcotest.run
    "staking-regressions"
    [
      ( "b5_denounce_deactivated",
        [
          Alcotest.test_case
            "Denounce on deactivated baker — expected rejection"
            `Quick
            tc_b5_denounce_deactivated;
        ] );
    ]
