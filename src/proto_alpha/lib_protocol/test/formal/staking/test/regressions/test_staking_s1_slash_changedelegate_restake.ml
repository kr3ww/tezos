(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** S1 regression — 100 % slash + ChangeDelegate + re-stake + full unstake.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  UNCOVERED_EDGE_CASES.md §"Tier 1 — Fully-slashed pool
                interactions" / "S1 — 100% slash → ChangeDelegate →
                re-stake → full unstake".  Closes the highest-priority
                open row in the prioritisation table (P1, very-high
                yield).
    Status:     GREEN expected.  On RED: this is a likely (a)/(a')
                divergence on the I18 boundary — file a Finding per
                CONFORMANCE_POLICY.md §Phase 2 and stop.

    What this scenario exercises.  The orphan-shares state
    [stk_staked_frozen = 0 ∧ stk_total_shares > 0] arising from a
    100 %-Denounce slash, combined with a [ChangeDelegate] +
    re-delegate + fresh stake/unstake cycle.  Per [Shares.v:655–663]
    ([apply_slash_violates_i18], Finding 22) the spec does NOT preserve
    [I18] through [apply_slash] when [pct = 10_000].  No prior test
    pinned what happens AFTER the spec enters this state and the
    staker subsequently exits + re-enters the pool.

    Fixture.  Built with [params_pdb100] / [test_constants_pdb100]
    (Mandate A.1, session 26) so a single Denounce drains the entire
    pool.  At [p_db = 100 %] the slash's [a_tot = initial_frz];
    spec's [apply_slash] drives [sf → 0] and the orphan shares
    [ts > 0] state is reached in one Denounce.

    Harness adaptation from the original UNCOVERED §S1 wording.  The
    "re-stake with a different baker" piece is RELAXED: the harness's
    [SetDelegate i] registers staker[i] under [env.baker_pkh] only
    (see [test_helpers/staking_machine.ml:540]), so re-delegation
    targets the SAME baker.  This still exercises the load-bearing
    boundary: spec's [do_stake] external case re-entering a pool with
    [sf = 0 ∧ ts > 0] takes the boot path ([shares = tez]), matching
    [proto_alpha]'s [stake] entrypoint behaviour.  The "different
    baker" detail was about ensuring the re-stake is a fresh delegation
    transition and a fresh pool snapshot — both are present here via
    [ChangeDelegate] (drops staker from [stk_delegated_set]) +
    [SetDelegate] (re-adds), and the post-slash pool is structurally
    "fresh" because [sf = 0] forces the boot path.

    Post-ChangeDelegate ExternalStake protection.  Per
    [test_staking_a2_post_changedelegate_externalstake.ml] (closed as
    (a') 2026-04-22) and the spec's [stk_delegated_set] guard,
    [ExternalStake] from an undelegated staker is rejected
    symmetrically by spec and proto.  This regression therefore inserts
    a [SetDelegate 0] BETWEEN [ChangeDelegate 0] and the re-stake.

    Cycle arithmetic (test_constants_pdb100, empirically observed).
      d = 4, r = 2, baker_self_stake = 200 G mutez, p_db = 100 %.
      C_init ≈ 4 (build).
      c=4   ExternalStake(0, 100M)  → S has 200 M position (build + this).
      c=5–9 TickCycle × 5            → initial_frz[9] populated.
      c=9   Denounce 9               → pending += (9, 100 %).
      c=10  TickCycle                → filter m<10 keeps (9,_) deferred.
      c=11  TickCycle                → filter m<11 applies (9,_).  At
                                       p_db=100 %, a_tot ≈ 200.4 G; the
                                       split gives a_own ≈ all of own
                                       and a_ext ≈ all of external.
                                       sf → 0; ts retained (orphan).
                                       Baker forbidden.
      c=12  TickCycle                → unforbid window opens.
      c=13  TickCycle                → unforbid completes (matches
                                       cmap_get(new_cycle - 1) check
                                       per stk_initial_frz fix
                                       2026-04-20).
      c=13  ChangeDelegate 0         → S exits baker;
                                       stk_delegated_set −= S.
      c=13  SetDelegate 0            → S re-delegates to baker;
                                       stk_delegated_set += S.
      c=13  ExternalStake(0, 50M)    → boot path (sf=0): shares = tez.
                                       Now sf = 50 M, ts > old + 50 M.
      c=14–17 TickCycle × 4          → snapshots; c=17.
      c=17  ExternalUnstake(0, 250M) → tau > max_tez → Sub-case B
                                       full unstake. Request queued at
                                       ureq_cycle = 17.
      c=18–23 TickCycle × 6          → c = 23 ≥ 17 + d + r = 23.  Queue
                                       matures.
      c=23  Finalize                 → payout drawn through orphan-
                                       shares-aware redemption path.
                                       Lockstep check confirms
                                       proto's finalize_unstake matches.

    Key invariants empirically expected (based on prior session-22+
    learnings):

    - [Denounce m] uses current cycle (= [stk_cycle] at Denounce
      time) — proto's [Op.double_baking] produces evidence at the
      current block; matched by [Denounce m=9] when staker is at c=9.
    - [Reactivate] is NOT emitted: at p_db=100 % the baker is
      forbidden (post-Denounce) but not deactivated (deactivation
      requires [tolerated_inactivity_period] cycles of silence).
      Forbidden lifts naturally as cycles tick under
      [test_constants_pdb100.consensus_threshold_size = 0].
    - [SetDelegate] is idempotent — re-registering an already-present
      delegation (e.g. immediately after [ChangeDelegate] on the same
      cycle) is a no-op in both model and proto.

    Property checked.  Strict integer equality on three projection
    fields (stk_self_stake, stk_staked_frozen, stk_total_shares) after
    every step (CONFORMANCE_POLICY.md §"The one rule").  At Finalize,
    the staker's payout matches proto's [finalize_unstake] exactly. *)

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
    (* c=9 — Denounce at current cycle.  Pending += (9, 100 %). *)
    Denounce 9;
    (* c=10 — slash deferred one tick (filter m < new_cycle). *)
    TickCycle;
    (* c=11 — slash applied; sf → 0, orphan shares created. *)
    TickCycle;
    (* c=12, c=13 — unforbid window. *)
    TickCycle;
    TickCycle;
    (* Exit baker.  Spec drops S from stk_delegated_set. *)
    ChangeDelegate 0;
    (* Re-delegate to (same, only) baker.  Spec re-adds S. *)
    SetDelegate (0, 0);
    (* Re-stake.  Boot path: sf = 0 → shares = tez. *)
    ExternalStake (0, 50_000_000);
    (* c=14..17 — snapshots for the new request. *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    (* c=17 — Sub-case B full unstake; ureq_cycle = 17. *)
    ExternalUnstake (0, 250_000_000);
    (* c=18..23 — queue maturity (d + r = 6). *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    (* c=23 — Finalize.  Orphan-shares-aware payout. *)
    Finalize;
  ]

let run_s1 () =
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

let test_s1 =
  QCheck2.Test.make
    ~name:"staking_s1_slash_changedelegate_restake"
    ~count:1
    ~print:(fun () ->
      "S1 — 100%-slash → ChangeDelegate → re-stake → full unstake")
    (QCheck2.Gen.return ())
    (fun () -> extract_qcheck_tzresult (run_s1 ()))

let () =
  Alcotest.run
    "staking-regressions"
    [("s1_slash_changedelegate_restake", [QCheck_alcotest.to_alcotest test_s1])]
