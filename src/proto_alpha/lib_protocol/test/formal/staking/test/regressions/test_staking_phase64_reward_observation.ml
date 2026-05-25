(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Phase 6.4 characterisation — multi-baker lockstep under non-zero
    block-issuance rewards.

    Component:  Protocol (staking) / formal conformance regression
    Reference:  JOURNAL.md session 33f (Phase 6.4); Phase 6.3 added
                strict per-baker lockstep on all 3 bakers under
                [test_constants] with [base_total_issued_per_minute =
                Tez.zero], so non-primary bakers' frozen state stays
                static and lockstep holds trivially.  This file
                stress-tests that property under [test_constants_with_
                issuance], where baker_1 — forced to bake replacement
                blocks after [Denounce 0] — would accrue rewards.

    Status (after Phase 6.6.2.b reward injection, session 33h).

    Phase 6.6.2.b refactored ValidationMachine.apply_step to bake
    one block at a time (replacing Block.bake_until_n_cycle_end for
    TickCycle) and inject [do_reward_net (proposer) rho_spec] after
    each block.  [rho_spec] is computed via [RewardFormula.
    per_block_proposer_reward] (= fixed_portion + bonus only;
    attesting goes to attesters, distributed work deferred to a
    later sub-phase).

    Empirical impact on the reproducer (cumulative refinements):

    | sub-phase | drift | direction |
    |---|---:|---|
    | Phase 6.5 (no reward injection)            | -3 853     | baker_2: model under (missing all rewards) |
    | 6.6.2.b w/ fixed+bonus+attesting           | +7 196 392 | baker_2: model over (attesting included) |
    | 6.6.2.b w/ fixed+bonus (proposer only)     | +3 596 269 | baker_2: model over (bonus + AI coeff) |
    | 6.6.3 w/ fixed only                        | +1 796 250 | baker_2: model over (AI coeff alone) |
    | 6.6.3.b w/ live AI coeff                   | +24 398    | baker_2: model over (to_spendable miscredit) |
    | **6.6.5 w/ to_spendable subtraction (this)** | **−2**   | baker_0: model under by 2 mutez (staker/baker share rounding) |

    Phase 6.6.3 finding: under [test_constants_with_issuance]
    + [consensus_threshold_size = 0], proto bakes blocks WITHOUT
    attestations included — so bonus_per_slot is paid proportional
    to [slots_attested / total_committee] = 0 per block.  The full
    bonus weight in [Default_parameters.constants_test
    .issuance_weights.baking_reward_bonus_weight] is non-zero (it
    matches the fixed weight), but at runtime the bonus credited
    to the proposer is zero in our test setup.

    Phase 6.6.3.b: live AI coefficient queried from proto via
    [Delegate.Rewards.For_RPC.get_reward_coeff], converted from
    [Q.t] to [(num, den)] integer pair, threaded into the spec's
    [per_block_proposer_reward_for ~ai_coeff_num ~ai_coeff_den].
    Empirical observation: this closes ~99 % of the remaining gap
    (1.8M → 24K).  Most of the divergence WAS the AI coefficient.

    Phase 6.6.5: the +24K residual was diagnosed as the
    [to_spendable] portion of proto's [compute_reward_distrib]:
    a fraction of rho proportional to [weighted_delegated /
    total_stake] goes to the baker's spendable balance (NOT
    frozen deposits).  Originally the model had [stk_delegated =
    0] for bootstrap bakers (delegation amount untracked), so
    its [do_reward_split] computed [wdel = 0] and over-credited
    [stk_self_stake] by exactly that to_spendable amount.

    Phase 6.6.5+ (commit ec704f013c, 2026-04-27): [stk_delegated]
    is now a tracked field of [staking_state] — [build()] seeds
    it from proto's [weighted_delegated] via [query_baker_stake_
    split], and [apply_reward] credits [to_spendable = rho -
    (baker_inc + edge_inc + stakers_inc)] to [stk_delegated]
    directly, mirroring proto's [Shared_stake.compute_reward_
    distrib].  The harness no longer pre-subtracts [to_spendable]
    proto-side; [do_reward_net] is invoked with the full [rho].
    Empirical drop: 24,398 → −2 mutez (5 orders of magnitude).

    The remaining −2 mutez is in baker_0's pool (the only one
    with a staker), from rounding-direction differences between
    the model's [do_reward_split] and proto's
    [Shared_stake.share] in the staker/baker partition.  Proto
    uses [Tez_repr.mul_ratio ~rounding:Up] for the
    edge-over-stakers fraction; the model uses [ceil_div].  Same
    direction but different factor ordering produces the ±2
    mutez drift over the trajectory.  Closing it requires
    matching proto's [Shared_stake.share] formula exactly —
    deferred to Phase 6.6.6.

    Status semantics (Finding 7j closure, session 51, 2026-05-05):
    flipped to GREEN-when-lockstep-holds.

    Finding 7k closure (session 52, 2026-05-05; classification (a')
    OUT-OF-SCOPE per CONFORMANCE_POLICY §3b user-gated, resolved via
    (c) harness compensation): the carried 211-mutez residual was
    traced to spec's [do_set_delegate] not adding caller's spendable
    balance to the new delegate's [stk_delegated], propagating through
    [snap_value]'s [stk_snap_min / W] term into a per-cycle bias on
    baker_0's reward credits.  Spec abstracts over delegator-balance
    accounting by design (per-baker pool model, no delegator tez);
    closing the gap formally requires composing with the token CMBT
    and is deferred to a future delegation/token composition layer.
    Harness now compensates at op-application time via
    [bump_delegated_for_set_delegate].  Lockstep is exact across the
    scenario; tolerance dropped from 500 mutez to 10 mutez (safety
    floor for any future micro-divergence below the noise floor).

    See [theories/ConsensusStakingSpec.v::do_set_delegate] truthful
    docstring, [StakingSpec.tex §"T8" "Out of scope" paragraph], and
    [STATUS.md §"Trust root" Finding 7k] for the full record. *)

open Staking_machine

let scenario _env _sigma =
  [
    (* c=4 — staker tops up baker_0's pool. *)
    ExternalStake (0, 100_000_000);
    (* c=5..9 — populate snapshots. *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    (* c=9 — Denounce.  baker_0 forbidden; baker_1 starts baking. *)
    Denounce 9;
    (* c=10..15 — six cycles where baker_1 is the active baker.
       Under non-zero issuance these cycles' baked blocks credit
       rewards to baker_1. *)
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
    TickCycle;
  ]

(* Finding 7j closure follow-up (session 51, 2026-05-05): enable drift
   tolerance internally so the regression encodes its own acceptance
   threshold.  Existing diagnostic env vars
   ([STAKING_TOLERATE_SMALL_DRIFT], [STAKING_DRIFT_LIMIT]) keep working
   for ad-hoc external invocations that want a different threshold.

   Finding 7k closure (session 52, 2026-05-05): tightened from 500 to
   10 mutez after harness compensation closed the do_set_delegate gap.
   Lockstep is now exact; the 10-mutez floor is a conservative safety
   buffer for future micro-divergence below the noise floor. *)
let enable_residual_tolerance () =
  if Option.is_none (Sys.getenv_opt "STAKING_TOLERATE_SMALL_DRIFT") then
    Unix.putenv "STAKING_TOLERATE_SMALL_DRIFT" "1" ;
  if Option.is_none (Sys.getenv_opt "STAKING_DRIFT_LIMIT") then
    Unix.putenv "STAKING_DRIFT_LIMIT" "10"

let run_phase64 () =
  enable_residual_tolerance () ;
  let specs = {baker_self_stake = 200_000_000; staker_amount = 100_000_000} in
  let open Lwt_result_syntax in
  Lwt_main.run
    (let promise =
       let* blk0, n0, env =
         (* Finding 7h closure (session 48, 2026-05-05): omit [~params]
            so [build] auto-derives from [test_constants_with_issuance_
            and_attestations] via [params_of_constants].  Pre-fix, this
            call passed [~params:params_pdb100] (p_db = 100) alongside
            test constants with proto's default p_db = 5 %, producing
            a 20× slash mismatch at scenario cycle 11
            (model = 99 867 mutez vs proto = 190 G mutez on baker_0
            stk_self_stake).  Now params and test_constants are
            structurally coupled and the slash percentages match. *)
         build
           ~test_constants:test_constants_with_issuance_and_attestations
           specs
       in
       let steps = scenario env n0 in
       let* _ = ValidationMachine.run env steps (blk0, n0) in
       return ()
     in
     let dump_on =
       match Sys.getenv_opt "STAKING_PHASE64_DUMP" with
       | Some ("1" | "true") -> true
       | _ -> false
     in
     Lwt.catch
       (fun () ->
         Lwt.bind promise (function
           | Ok () -> Lwt.return `Run_completed
           | Error errs ->
               if dump_on then
                 Format.eprintf
                   "[phase64 6.6.5 dump] %a@."
                   Error_monad.pp_print_trace
                   errs ;
               Lwt.return (`Run_errored errs)))
       (fun exn ->
         if dump_on then
           Format.eprintf "[phase64 6.6.5 raise] %s@." (Printexc.to_string exn) ;
         Lwt.return (`Run_raised exn)))

(* Finding 7j closure follow-up (session 51, 2026-05-05): polarity
   FLIPPED.  Pre-flip semantics: GREEN-when-divergence-holds (any
   exception/error from [ValidationMachine.run] = success).
   Post-flip semantics: GREEN-when-lockstep-holds — completing the
   scenario without a tolerated-drift breach is success; any error or
   exception is failure with the actual diagnostic surfaced. *)
let tc_phase64 () =
  match run_phase64 () with
  | `Run_completed -> ()
  | `Run_errored errs ->
      Alcotest.failf
        "Phase 6.4 reproducer: ValidationMachine.run errored — divergence \
         exceeded tolerated 10-mutez safety floor or a new gap emerged.  \
         Trace: %a"
        Error_monad.pp_print_trace
        errs
  | `Run_raised exn ->
      Alcotest.failf
        "Phase 6.4 reproducer: ValidationMachine.run raised — divergence \
         exceeded tolerated 10-mutez safety floor or a new gap emerged.  \
         Exception: %s"
        (Printexc.to_string exn)

let () =
  Alcotest.run
    "staking-regressions"
    [
      ( "phase64_reward_observation",
        [
          Alcotest.test_case
            "Phase 6.4 reproducer: multi-baker lockstep under non-zero \
             issuance + Denounce + slash window (GREEN-when-lockstep-holds, \
             10-mutez safety floor after Finding 7k)"
            `Quick
            tc_phase64;
        ] );
    ]
