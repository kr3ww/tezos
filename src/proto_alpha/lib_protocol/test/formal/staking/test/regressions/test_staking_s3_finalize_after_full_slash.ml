(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S3 regression — Finalize a matured unstake request after the pool
    is fully slashed.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 1 — Fully-slashed pool
                interactions" / "S3 — Finalize a matured unstake request
                after the pool is fully slashed".  Tier-1 P0; closes
                the highest-priority remaining row in the
                prioritisation table after S1 (closed session 31) and
                B.1 (closed session — partial-slash variant).
    Status:     GREEN expected.  On RED: likely (a)/(a') divergence on
                the slash-history-aware finalize-payout path — file a
                Finding per CONFORMANCE_POLICY.md §Phase 2 and stop.

    What this scenario exercises.  The corner where:

    - An [ExternalUnstake] queues the staker's full position at cycle
      [ureq_cycle], reducing [stk_staked_frozen] toward 0 and burning
      all of the staker's shares.
    - A subsequent [Denounce] at p_db = 100 % then drains 100 % of the
      remaining own_frozen AND slashes the queued unstaked-frz bucket
      (via [slash_buckets] in the cycle window).
    - At Finalize, the staker's matured request payout is drawn through
      the [do_payout]/[apply_slashes] path.  Since the slash misbehaviour
      cycle [m = ureq_cycle + 1] satisfies the slashable-window gate
      [c - slashing_delay ≤ m ≤ c + slashable_deposits_period] for the
      request's [ureq_cycle], the slash IS applied to the payout.  At
      p_db = 100 %, the deduction equals the full request amount → payout
      = 0.

    Difference from B.1.  B.1 (test_staking_b1_slash_crossing_unstake)
    covers the same ordering (unstake → tick → Denounce → tick → finalize)
    but at default p_db = 5 %, producing a partial-slash payout.  S3
    pins the corner [sf → 0] (FULL slash) where:

    - The deduction [ceil_div(t × 100, 100) = t] saturates the entire
      request amount.
    - Proto's [apply_slashes] under [sub_opt remain (slash_pct × amount)]
      hits the [Tez_repr.zero] floor.
    - Lockstep: spec's [max(0, t - t)] = proto's saturated zero,
      exactly.

    Fixture.  [params_pdb100] / [test_constants_pdb100] (Mandate A.1
    sidecar): single Denounce drains 100 % of the frozen pool, which is
    the [sf → 0] precondition S3 requires.

    Cycle arithmetic (test_constants_pdb100, mirrors B.1's offsets).
      d = 4 (consensus_rights_delay 2 + denunciation_period 1 +
             slashing_delay 1)
      r = 2 (max_slashing_period)
      C_init = 4 (build).
      c=4   ExternalStake(0, 100M)   → staker has 200 M position
                                       (build seeded 100 M; this adds
                                       another 100 M).
      c=5–9 TickCycle × 5             → initial_frz[9] populated.
      c=9   ExternalUnstake(0, 300M)  → tau > max_tez → Sub-case B full
                                       unstake.  All 200 M of staker's
                                       tez moved to unstaked_frz[9].
                                       stk_staked_frozen → 0,
                                       stk_total_shares → 0.  Request
                                       queued at ureq_cycle = 9.
      c=10  TickCycle                 → c advances; slash defer-window.
      c=10  Denounce 10               → pending += (10, 100 %).
      c=11  TickCycle                 → filter m<11 keeps (10,_) pending.
      c=12  TickCycle                 → filter m<12 applies (10,_).  At
                                       p_db=100 %:
                                       a_tot = initial_frz[10] ≈ 200 G;
                                       slash drains stk_self_stake → 0;
                                       slash_buckets hits unstaked_frz[9]
                                       bucket → bucket → 0 (or close);
                                       slash_hist += (10, 10000 bps).
      c=13–16 TickCycle × 4           → c = 16 ≥ ureq_cycle + d + r = 15.
                                       Queue matures.
      c=16  Finalize                  → do_payout looks at slash_hist;
                                       slash at m=10 satisfies gate
                                       [c-1=15 ≤ m=10? NO]... wait, the
                                       gate is [ureq_cycle - 1 ≤ m ≤
                                       ureq_cycle + Sp].  With
                                       ureq_cycle=9 and Sp=1:
                                       [8 ≤ 10 ≤ 10] → applies.
                                       Deduction = ceil_div(t × 10000,
                                       10000) = t.  Payout = max(0, 0)
                                       = 0.  Proto's [apply_slashes]
                                       computes the same.

    Property checked.  Strict integer equality on the three projection
    fields ([stk_self_stake], [stk_staked_frozen], [stk_total_shares])
    after every step (CONFORMANCE_POLICY.md §"The one rule").  At
    Finalize, the staker's payout matches proto's [finalize_unstake]
    exactly.

    Key invariants empirically expected.

    - [ExternalUnstake (0, 300M)] runs Sub-case B (tau ≥ max_tez), full
      unstake; spec drops [stk_total_shares] to 0 and zeros
      [stk_staked_frozen].
    - At p_db=100 %, the cycle-12 [apply_one_pending] drains all of
      [stk_self_stake] and slashes [stk_unstaked_frz[9]] via
      [slash_buckets].  Proto's [cycle_end] applies the same slash via
      [Delegate_slashed_deposits_storage.apply_slashing] +
      [Unstaked_frozen_storage.apply_slash_to_unstaked_frozen].
    - The Finalize at c=16 is unblocked: the unstake queue entry has
      matured (16 ≥ 9 + d + r = 15), and the post-slash unstaked_frz
      bucket is the source of the (zero) payout. *)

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
    (* c=9 — Sub-case B full unstake.  All 200 M shares burned;
       request queued at ureq_cycle = 9; stk_staked_frozen → 0,
       stk_total_shares → 0. *)
    ExternalUnstake (0, 300_000_000);
    (* c=10 — TickCycle. *)
    TickCycle;
    (* c=10 — Denounce at current cycle.  Pending += (10, 100 %).
       MUST match current cycle: proto's Op.double_baking evidence is
       at the current block, and spec/proto align only when the spec's
       Denounce m matches that. *)
    Denounce 10;
    (* c=11 — slash deferred one tick (filter m < new_cycle). *)
    TickCycle;
    (* c=12 — slash applied; stk_self_stake → 0, unstaked_frz[9]
       bucket slashed via slash_buckets.  Slash_hist += (10, 10000 bps). *)
    TickCycle;
    (* c=13..16 — queue matures (16 ≥ 9 + d + r = 15). *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    (* c=16 — Finalize.  Slash-history-aware payout; at p_db=100 %
       the deduction equals the full request amount, so payout = 0.
       Lockstep check compares model's do_finalize against proto's
       finalize_unstake. *)
    Finalize;
  ]

let run_s3 () =
  let open Lwt_result_syntax in
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  let* blk0, sigma0, env =
    build ~params:params_pdb100 ~test_constants:test_constants_pdb100 specs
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

let test_s3 =
  QCheck2.Test.make
    ~name:"staking_s3_finalize_after_full_slash"
    ~count:1
    ~print:(fun () ->
      "S3 — Finalize a matured unstake request after the pool is fully \
       slashed (p_db = 100 %)")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_s3 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [("s3_finalize_after_full_slash", [QCheck_alcotest.to_alcotest test_s3])]
