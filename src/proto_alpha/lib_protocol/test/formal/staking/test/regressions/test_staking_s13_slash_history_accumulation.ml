(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S13 regression — Slash-history accumulation: single-slash pattern
    + extended cycle progression.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 4 — Slash-history
                saturation" / "S13 — Accumulate slash_history toward
                the 100% cap and beyond".  Tier-4 P2.
    Status:     GREEN expected.  On RED: likely (a)/(a') divergence on
                the [apply_one_pending] / [do_eff_pct] / [slash_hist]
                accumulation path — file a Finding per
                CONFORMANCE_POLICY.md §Phase 2.

    What this scenario pins.  A single Denounce against baker_0 produces
    a [(m, p_db)] entry in [stk_pending].  At the next applicable tick,
    [apply_one_pending] runs:

    - [do_eff_pct sigma m p_db] = [Z.min 100 (slash_hist[m] + p_db) -
      slash_hist[m]] computes the effective slash, capped at 100 −
      slash_hist[m].
    - [do_slash_split] partitions the slash into ([a_own], [a_ext]).
    - [apply_slash_amounts] decrements [stk_self_stake] and
      [stk_staked_frozen].
    - [stk_slash_hist[m]] is updated to [slash_hist[m] + e].

    Lockstep ✓ across the full slash + extended-tick progression
    confirms proto's [Delegate_slashed_deposits_storage.apply_slashing]
    + [Unstaked_frozen_storage.apply_slash_to_unstaked_frozen] agree
    with the model's slash-history accounting on every step.

    Limitation — multi-slash same-baker / "beyond cap" not reachable.
    The full S13 description asks for repeated Denounces driving
    cumulative slash to the cap and beyond.  Two structural barriers
    block this in the current harness with [test_constants]:

    1. After Denounce, baker is forbidden ([Guard 5] in
       [do_denounce]); unforbid takes ≈ 4 cycles for the snapshot
       window to advance to a post-slash [stk_initial_frz] entry.
    2. While forbidden, [stk_last_activity] does NOT update.  After
       [tolerated_inactivity_period = 2] cycles of forbidden silence,
       baker AUTO-DEACTIVATES (Finding 4f path).  Once deactivated,
       [Guard 4] in [do_denounce] rejects subsequent Denounces.

    The unforbid window (~4 cycles) is LONGER than
    [tolerated_inactivity_period] (2 cycles), so a baker that's
    Denounced once will deactivate before becoming re-Denouncable.
    [test_staking_b5_denounce_deactivated.ml] (Mandate B.5 / S14)
    pins this rejection symmetrically across spec and proto.

    Reaching multi-slash same-baker requires either:
    - (a) A custom fixture with [tolerated_inactivity_period] >>
      unforbid-window so unforbid happens before deactivation.
    - (b) A multi-baker setup where each Denounce targets a different
      baker (but then [slash_hist[m]] doesn't accumulate per-baker —
      defeats the purpose).

    "Beyond cap" via accumulating slash_hist[m] > 100 for the same m
    is structurally unreachable under the current harness (proto won't
    accept multiple double_baking ops at the same level/round/slot
    on the same baker).  Closing fully would require either harness
    extension or moving to a Crowbar-style synthetic state injection.

    This S13 regression covers the SINGLE-slash accumulation path: it
    pins that one Denounce produces one slash_hist entry and that
    proto's Delegate_slashed_deposits_storage state agrees, across
    extended cycle progression.  Multi-slash + beyond-cap deferred.

    Cycle arithmetic (test_constants, default p_db = 5 %).
      C_init = 4.
      c=4    ExternalStake(0, 100M)     → 200 M position.
      c=5–9  TickCycle × 5               → snapshots populated.
      c=9    Denounce 9                  → pending += (9, 5).
                                          baker forbidden.
      c=10   TickCycle                   → slash deferred.
      c=11   TickCycle                   → slash applied;
                                          slash_hist[9] = 5;
                                          stk_self drops by 5 % of
                                          initial_frz[9].
      c=12–17 TickCycle × 6               → extended progression with
                                          slash_hist holding (9, 5).
                                          Baker auto-deactivates after
                                          tolerable_inactivity_period
                                          cycles of forbidden silence.
                                          Lockstep ✓ confirms proto's
                                          per-cycle bookkeeping holds
                                          under the post-slash state.

    Property checked.  Strict integer equality on the three projection
    fields after every step. *)

open Staking_machine

let scenario _env _sigma =
  [
    (* c=4 — staker tops up to 200 M total position. *)
    ExternalStake (0, 100_000_000);
    (* c=5..9 — populate initial_frz snapshots for cycle 9. *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    (* c=9 — Denounce.  pending += (9, 5).  baker forbidden. *)
    Denounce 9;
    (* c=10 — slash deferred. *)
    TickCycle;
    (* c=11 — slash applied; slash_hist[9] = 5. *)
    TickCycle;
    (* c=12..17 — extended progression while baker remains forbidden,
       then auto-deactivates after tolerable_inactivity_period cycles
       of silence.  Lockstep ✓ across each tick confirms the
       slash-history accounting holds under the post-slash state. *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
  ]

let run_s13 () =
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

let test_s13 =
  QCheck2.Test.make
    ~name:"staking_s13_slash_history_accumulation"
    ~count:1
    ~print:(fun () ->
      "S13 — Slash-history accumulation (single-slash pattern + extended \
       cycle progression)")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_s13 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [
      ( "s13_slash_history_accumulation",
        [QCheck_alcotest.to_alcotest test_s13] );
    ]
