(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Mandate B.1 — S3 regression: finalize after a cross-cutting slash.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  COVERAGE_INSTRUCTIONS.md §"B.1 — S3: finalize after
                cross-cutting slash"
    Status:     GREEN expected (no Finding yet).  If this file ever
                surfaces a projection mismatch, it becomes a new Finding
                per CONFORMANCE_POLICY.md §Phase 2.

    What this scenario exercises.  An external staker's unstake request is
    queued in the delegate's pool, then a Denounce slashes the pool
    before the request matures.  At Finalize, the staker receives the
    (partially-slashed) payout.  The edge this regression pins:

    - The unstake request carries a tez amount computed at pre-slash
      sf/ts ratio, but at Finalize the payout is drawn from the post-
      slash sf — so the request's slash_hist deductions must apply.
    - Proto's `finalize_unstake` entrypoint applies slash_hist from
      every cycle between [ureq_cycle..stk_cycle] that has a pending
      denunciation affecting this staker's bucket.
    - Model's [do_finalize] computes the same via [sum_deductions] over
      slash_hist[ureq_cycle..stk_cycle].
    - Lockstep check: S's post-Finalize balance equals proto's
      [finalize_unstake] result, exactly, by strict integer equality on
      the three projection fields (CONFORMANCE_POLICY §"The one rule").

    Cycle arithmetic (under test_constants, verified empirically).
      d = 4 (consensus_rights_delay + slashing_delay + 1)
      r = 2 (max_slashing_period)
      C_init = 4 (== activation_delay + 1, empirically observed via
                  build; includes a few bake_until_n_cycle_end cycles)

      c=4  : setup done (baker self-staked ≈ 200.2 G mutez, staker
             externally staked 100 M via build).
             ExternalStake (0, 100) M more → staked = 200 M, shares = 200 M.
      c=9  : after TickCycle × 5; initial_frz snapshots populated.
             ExternalUnstake (0, 300) M triggers [do_request_unstake] Sub-
             case B (max_tez ≤ tau → unstake all).  Request queued at
             ureq_cycle = 9.  Pool: sf = 0, ts = 0.
      c=10 : TickCycle.
             Denounce 10 (at current cycle — this matches proto's
             Op.double_baking, which always produces evidence at the
             CURRENT block; using a past cycle m<stk_cycle would
             desync model and proto because proto would slash c=10
             regardless of m).  Pending += (10, p_db).
      c=11 : TickCycle — pre-cycle 10; filter m<10 → (10,_) NOT
             applicable; slash deferred one tick.
      c=12 : TickCycle — pre-cycle 11; filter m<11 → (10,_)
             APPLICABLE; apply_one_pending slashes pool.  At p_db=5%,
             b = initial_frz[10] ≈ 200.4 G; a_tot = 5% × 200.4G
             ≈ 10.02 G; F = 200.2 G, X = 0 (sf was already 0 from the
             Sub-case B unstake).  Slash split: a_own = 10.02 G,
             a_ext = 0.  Model's stk_self_stake drops to ≈ 190.18 G.
             Proto's cycle_end(10+slashing_delay=11) applies the
             double-baking slash at this tick; own_frozen drops to the
             same 190.18 G.  Lockstep ✓.
      c=16 : after TickCycle × 4 more (cycle 12 → 16).  Unstake
             request at ureq_cycle = 9 matures (16 ≥ 9 + d + r = 15).
             Finalize pays out the staker's redeemed tez.  Lockstep
             check confirms payout matches proto's finalize_unstake.

    Prerequisite.  A.1 fixture (params_pdb100) is NOT required — this
    scenario runs at default p_db = 5 %, and the slash is partial but
    non-zero, exercising the slash-history-crossing-finalize path.

    Key invariants empirically confirmed:

    - Denounce m must use current cycle (not a past cycle) — proto's
      Op.double_baking produces evidence at current block; spec + proto
      agree only when m = stk_cycle at Denounce time.
    - Reactivate is NOT emitted here — baker becomes forbidden after
      Denounce but not yet deactivated (requires
      tolerated_inactivity_period = 2 cycles of silence).  The spec's
      do_reactivate now guards on stk_deactivated = true (tightened
      2026-04-22 as classification (a) spec wrong, matching proto's
      Active_delegate error), so emitting Reactivate on an active
      baker returns None in both model and proto. *)

open Staking_machine

let scenario _env _sigma =
  [
    (* Staker deposits 100M more on top of the init_sigma 100M. *)
    ExternalStake (0, 100_000_000);
    (* TickCycle × 5 so initial_frz snapshots are populated for the
       cycle we'll denounce; c goes 4 → 9. *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    (* Staker unstakes everything (Sub-case B) — tau > max_tez.
       Request queued at ureq_cycle = 9. *)
    ExternalUnstake (0, 300_000_000);
    (* TickCycle → c = 10. *)
    TickCycle;
    (* Denounce at current cycle (10).  MUST match current cycle: proto's
       Op.double_baking evidence is at the current block, and spec/proto
       align only when the spec's Denounce m matches that. *)
    Denounce 10;
    (* TickCycle → c = 11; apply_one_pending filter m < 11 keeps (10,_)
       deferred by one tick. *)
    TickCycle;
    (* TickCycle → c = 12; filter m < 12 applies (10,_); slash drains
       ≈ 5 % of initial_frz[10] from self_stake.  Proto's
       cycle_end(11) also applies the double-baking slash here.
       Lockstep ✓. *)
    TickCycle;
    (* TickCycle × 4 → c = 16 ≥ 9 + d + r = 15; queue matures. *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    (* Finalize: staker's matured request redeemed through a
       slash-history-aware payout.  Lockstep check compares model's
       do_finalize against proto's finalize_unstake. *)
    Finalize;
  ]

let run_b1 () =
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

let test_b1 =
  QCheck2.Test.make
    ~name:"staking_b1_slash_crossing_unstake"
    ~count:1
    ~print:(fun () -> "B.1 — finalize after cross-cutting slash")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_b1 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [("b1_slash_crossing_unstake", [QCheck_alcotest.to_alcotest test_b1])]
