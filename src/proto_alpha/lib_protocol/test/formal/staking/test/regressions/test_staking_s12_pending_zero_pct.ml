(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S12 regression — Pending slash with [snd mp = 0] at the boundary.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 3 — Cycle-boundary timing
                edges" / "S12 — Pending slash with [snd mp = 0]".
                Tier-3 P2.
    Status:     GREEN expected.  On RED: likely (a)/(a') divergence on
                the [apply_one_pending] path with a 0 % pending entry —
                file a Finding per CONFORMANCE_POLICY.md §Phase 2.

    What this scenario pins.  Spec's [apply_one_pending_wf] requires
    [0 ≤ snd mp] for any pending entry [mp ∈ stk_pending].  Zero is
    the boundary.  S12 forces a [(m, 0)] entry by Denouncing under a
    fixture with [percentage_of_frozen_deposits_slashed_per_double_
    baking = Percentage.p0]: spec's [do_slash_pct Double_baking = p_db
    = 0]; pending += [(m, 0)]; at the next [tick_baker_cycle_end],
    [apply_one_pending] runs with the 0 % entry — a no-op slash.

    The lockstep check pins that:

    - Spec's [do_eff_pct sigma m 0] computes
      [Z.min 100 (h + 0) - h = 0].
    - Spec's [do_slash_split sigma 0] returns [(0, 0)] (a_tot = 0).
    - Spec's [apply_slash_amounts sigma 0 0] is a no-op on
      [stk_self_stake] / [stk_staked_frozen] / [stk_total_shares].
    - Proto's [Delegate_slashed_deposits_storage.apply_slashing] under
      `percentage_of_frozen_deposits_slashed_per_double_baking = 0 %`
      similarly produces a 0 % deduction.

    Both sides should agree on the no-op.

    Fixture.  [test_constants_pdb0] / [params_pdb0] from
    `test_helpers/staking_machine.ml` (analogous to
    [test_constants_pdb100]) — single-field override of
    [percentage_of_frozen_deposits_slashed_per_double_baking] to 0 %.

    Cycle arithmetic.
      C_init = 4.
      c=4    ExternalStake(0, 100M)   → 200 M staker position.
      c=5–9  TickCycle × 5             → snapshots populated.
      c=9    Denounce 9                → pending += (9, 0 %).
      c=10   TickCycle                 → slash deferred.
      c=11   TickCycle                 → apply_one_pending fires on
                                        (9, 0).  No-op slash.
                                        Lockstep ✓.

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
    (* c=9 — Denounce.  pending += (9, 0 %). *)
    Denounce 9;
    (* c=10 — TickCycle. *)
    TickCycle;
    (* c=11 — apply_one_pending on (9, 0): no-op slash.  Lockstep ✓. *)
    TickCycle;
  ]

let run_s12 () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  let* blk0, sigma0, env =
    build ~params:params_pdb0 ~test_constants:test_constants_pdb0 specs
  in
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

let test_s12 =
  QCheck2.Test.make
    ~name:"staking_s12_pending_zero_pct"
    ~count:1
    ~print:(fun () ->
      "S12 — Pending slash with snd mp = 0 (no-op slash via p_db = 0 %)")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_s12 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [("s12_pending_zero_pct", [QCheck_alcotest.to_alcotest test_s12])]
