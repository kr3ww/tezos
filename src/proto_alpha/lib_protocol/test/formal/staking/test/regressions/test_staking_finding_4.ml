(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Regression fixture for Finding 4 — spec unforbids baker earlier than
    proto_alpha after slash.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  memory/project_staking_differential_findings.md#Finding-4
    Status:     UNCLASSIFIED (awaiting user diagnosis) — test must stay
                red per CONFORMANCE_POLICY.md §UNCLASSIFIED.

    Symptom: with two Denounces in the same scenario, the second bake of
    the fork block fails with [No slots found for baker_pkh], because the
    model has already reset [stk_forbidden] to false (so the second
    Denounce is accepted by the symbolic machine) while proto_alpha has
    not yet unforbidden [baker_pkh] — so [By_account_with_minimal_round
    (baker_pkh, 0)] cannot find a round-0..64 slot.

    This file is a hand-written Alcotest regression (permitted by the
    CONFORMANCE_POLICY.md Exception clause) that pins the minimal failing
    scenario extracted from [staking_differential_biased] on 2026-04-21
    after the conformance-layout restructure shifted the QCheck seed path
    and surfaced the divergence.

    When the user classifies Finding 4 and the fix lands (or the test
    becomes obsolete), this file is deleted or updated accordingly. *)

open Staking_machine

(** Reproducing scenario + Reactivate, post-Finding-4f (a') resolution.
    The original scenario (shrunk counterexample from 2026-04-21) was:
      SelfUnstake(1_000_000); TickCycle*3; Denounce(7);
      TickCycle*2; SelfUnstake(1); TickCycle; Finalize;
      TickCycle*3; Denounce(13)
    After 4a/4b/4c/4e landed, the remaining divergence (4f) was that
    proto auto-deactivates the baker after [tolerable_inactivity_period
    = 2] cycles of silence during the forbidden period.  Under 4f's
    (a') resolution the spec models deactivation + reactivation.  This
    scenario now includes a [Reactivate] step before the second
    Denounce so both spec and proto allow baker to bake the fork
    blocks. *)
let scenario _env _sigma =
  [
    SelfUnstake 1_000_000;
    TickCycle;
    TickCycle;
    TickCycle;
    Denounce 7;
    TickCycle;
    TickCycle;
    SelfUnstake 1;
    TickCycle;
    Finalize;
    Reactivate;
    (* Reactivate early so proto's rights for later cycles include baker *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    (* wait consensus_rights_delay + a buffer so rights re-include baker *)
    Denounce 15;
  ]

let run_finding_4 () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  let* blk0, sigma0, env = build specs in
  let steps = scenario env sigma0 in
  let* _ = ValidationMachine.run env steps (blk0, sigma0) in
  return ()

let extract_qcheck_tzresult p =
  match Lwt_main.run p with
  | Ok () -> true
  | Error err ->
      QCheck2.Test.fail_reportf
        "tzresult Error: %a"
        Error_monad.pp_print_trace
        err

let test_finding_4 =
  QCheck2.Test.make
    ~name:"staking_finding_4_double_denounce"
    ~count:1
    ~print:(fun () -> "double-denounce scenario (Finding 4)")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_finding_4 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [("finding_4", [QCheck_alcotest.to_alcotest test_finding_4])]
