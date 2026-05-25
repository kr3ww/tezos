(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S11 regression — ExternalStake at cycle boundary + Denounce for
    that cycle.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 3 — Cycle-boundary timing
                edges" / "S11 — ExternalStake exactly at cycle boundary
                + Denounce for that cycle".  Tier-3 P2.
    Status:     GREEN expected.  On RED: likely (a)/(a') divergence on
                whether the new stake is included in the
                [stk_initial_frz] snapshot used by the slash
                calculation.

    What this scenario pins.  An [ExternalStake] fires in cycle K, then
    [Denounce] fires in the SAME cycle K.  At end-of-cycle K,
    [tick_baker_cycle_end] writes [snap_unforbid := stk_self_stake +
    allowed_ext] to [stk_initial_frz[K + RightsDelay - 1]].  The
    Denounce's pending entry [(K, p_db)] applies later, drawing on
    [initial_frz[K]] for [b] (the slash base) — so the question is
    whether the in-cycle ExternalStake's contribution is included in
    [b] when the slash applies.

    Difference from B.1 / S3.  B.1 / S3 do ExternalStake at cycle 4,
    then TickCycle×5 to cycle 9, then Denounce 9 — the stake is in a
    DIFFERENT cycle from the Denounce.  S11 collapses the two into the
    same cycle so the boundary alignment is forced.

    Cycle arithmetic.
      C_init = 4.
      c=4–8  TickCycle × 4             → populate snapshots; c = 8.
      c=8    ExternalStake(0, 100M)    → IN CYCLE 8 — adds to staker
                                        position.  initial_frz[8] is
                                        captured at end-of-cycle 8 and
                                        SHOULD include this addition.
      c=8    Denounce 8                → IN CYCLE 8.  pending += (8, 5%).
      c=9    TickCycle                 → end-of-cycle-8: initial_frz[8]
                                        captured (post-stake);
                                        slash deferred.
      c=10   TickCycle                 → slash applies, drawing on
                                        initial_frz[8] which DOES
                                        include the cycle-8
                                        ExternalStake contribution.
                                        Lockstep ✓.

    Property checked.  Strict integer equality on the three projection
    fields after every step. *)

open Staking_machine

let scenario _env _sigma =
  [
    (* c=4..8 — populate initial_frz snapshots for cycle 8. *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    (* c=8 — ExternalStake IN CYCLE 8.  initial_frz[8] should capture
       this when the cycle-end fires. *)
    ExternalStake (0, 100_000_000);
    (* c=8 — Denounce in the SAME cycle as the ExternalStake.  Pending
       += (8, 5 %).  Tests whether the snapshot-window alignment
       captures the cycle-8 stake. *)
    Denounce 8;
    (* c=9 — slash deferred.  end-of-cycle-8 captures initial_frz[8]
       including the post-ExternalStake state. *)
    TickCycle;
    (* c=10 — slash applies on initial_frz[8].  Lockstep ✓. *)
    TickCycle;
  ]

let run_s11 () =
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

let test_s11 =
  QCheck2.Test.make
    ~name:"staking_s11_stake_at_boundary_denounce"
    ~count:1
    ~print:(fun () ->
      "S11 — ExternalStake at cycle boundary + Denounce for that cycle")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_s11 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [
      ( "s11_stake_at_boundary_denounce",
        [QCheck_alcotest.to_alcotest test_s11] );
    ]
