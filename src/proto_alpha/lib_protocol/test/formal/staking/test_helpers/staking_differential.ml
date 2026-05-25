(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Differential scenario generators for the staking model.

    The default generator ([Staking_generator.gen_steps]) samples uniformly
    from [1 .. max_delta] for each operation — most draws land in
    bulk-stake territory and boundary values are visited only rarely.
    This module BIASES draws toward divergence-prone values and provides
    a handful of hand-crafted fixed scenarios that would be extremely
    unlikely to emerge from pure random generation.

    Divergence classes targeted:
    - [A] pseudotoken rounding (dust amounts, exact-redemption)
    - [B] cycle-boundary timing (rapid TickCycles, post-stake ticks)
    - [C] denounce edges (same-cycle re-denounce, 100% cap)
    - [D] forbidden-baker recovery (unforbid threshold boundary)
    - [E] full-lifecycle archetypes (external round-trip, slash squeeze) *)

open Staking_machine
open QCheck2.Gen

type 'a optgen = 'a option QCheck2.Gen.t

(* =========================================================================
   Boundary-value bakers
   ========================================================================= *)

(** Candidate stake/unstake deltas that tend to expose rounding and
    boundary behaviour. *)
let boundary_small : int list = [1; 2; 100; 1_000; 1_000_000]

(** Values that land the baker's self-stake just above
    [baking_safe_minimum_mutez].  We do not push down to
    [minimal_stake_mutez] because the test's two-baker setup would leave
    baker1 with too few rights to bake Denounce forks reliably; the model
    does not distinguish the two thresholds, so coverage is unaffected. *)
let around_safe_minimum ~(self_stake : StakingModel.Mutez.t) : int list =
  let self_int = StakingModel.Mutez.to_int self_stake in
  let m_int = StakingModel.Mutez.to_int baking_safe_minimum_mutez in
  let max_drop = self_int - m_int in
  Stdlib.List.filter
    (fun d -> d >= 1 && d <= max_drop)
    [max_drop; max_drop - 1; max_drop - 100]

(* =========================================================================
   Biased per-op generators (all guard against model state)
   ========================================================================= *)

(** SelfStake biased toward boundary values. *)
let genopt_boundary_self_stake (env : env) (sigma : StakingModel.staking_state)
    : step optgen =
  let open StakingModel in
  if sigma.stk_forbidden then return None
  else
    let remaining_mz = Mutez.(env.params.k - sigma.stk_self_stake) in
    if Mutez.(remaining_mz <= zero) then return None
    else
      let remaining = Mutez.to_int remaining_mz in
      let candidates =
        Stdlib.List.filter (fun d -> d <= remaining) boundary_small
      in
      match candidates with
      | [] -> return None
      | _ ->
          let* d = oneofl candidates in
          return (Some (SelfStake d))

(** ExternalStake biased toward dust.  Single-staker-focused (index 0); the
    biased differential generator does not exercise multi-staker depth. *)
let genopt_boundary_external_stake (env : env)
    (sigma : StakingModel.staking_state) : step optgen =
  let open StakingModel in
  let sf = sigma.stk_staked_frozen in
  let ts = sigma.stk_total_shares in
  let s0_delegated = Stdlib.List.mem staker_addr sigma.stk_delegated_set in
  if sigma.stk_forbidden then return None
  else if Mutez.(env.params.k = zero) then return None
  else if not s0_delegated then return None
  else if Mutez.(sf = zero) && Shares.(ts > zero) then return None
  else
    let* d = oneofl boundary_small in
    return (Some (ExternalStake (0, d)))

(** SelfUnstake that lands on or near [baking_safe_minimum_mutez]. *)
let genopt_boundary_self_unstake (_env : env)
    (sigma : StakingModel.staking_state) : step optgen =
  let open StakingModel in
  let self = sigma.stk_self_stake in
  let max_tau_mz = Mutez.(self - baking_safe_minimum_mutez) in
  if Mutez.(max_tau_mz <= zero) then return None
  else
    let max_tau = Mutez.to_int max_tau_mz in
    let candidates = around_safe_minimum ~self_stake:self in
    let pool =
      Stdlib.List.filter
        (fun d -> d >= 1 && d <= max_tau)
        (candidates @ boundary_small)
    in
    match pool with
    | [] -> return None
    | _ ->
        let* d = oneofl pool in
        return (Some (SelfUnstake d))

(** ExternalUnstake at dust + exact-redemption boundaries. *)
let genopt_boundary_external_unstake (_env : env)
    (sigma : StakingModel.staking_state) : step optgen =
  let open StakingModel in
  let sf = sigma.stk_staked_frozen in
  let ts = sigma.stk_total_shares in
  if Mutez.(sf <= zero) || Shares.(ts <= zero) then return None
  else
    let bal = staker_lookup staker_addr sigma.stk_ledger in
    if Shares.(bal <= zero) then return None
    else
      let max_tez_mz = do_redeem bal sf ts in
      if Mutez.(max_tez_mz <= zero) then return None
      else
        let max_tez = Mutez.to_int max_tez_mz in
        let candidates =
          Stdlib.List.filter
            (fun t -> t >= 1 && t <= max_tez)
            ([1; 2; max_tez; max_tez - 1] @ boundary_small)
        in
        match candidates with
        | [] -> return None
        | _ ->
            let* d = oneofl candidates in
            return (Some (ExternalUnstake (0, d)))

(** Combined differential-mode generator — heavy on TickCycle and boundary
    ops.  Stage A+C (2026-04-30): [cycle] threaded explicitly. *)
let genopt_differential_step (env : env) (cycle : StakingModel.Cycle.t)
    (sigma : StakingModel.staking_state) : step optgen =
  Staking_generator.genopt_oneof
    [
      (* Boundary ops (preferred). *)
      genopt_boundary_self_stake env sigma;
      genopt_boundary_self_stake env sigma;
      genopt_boundary_external_stake env sigma;
      genopt_boundary_external_stake env sigma;
      genopt_boundary_self_unstake env sigma;
      genopt_boundary_external_unstake env sigma;
      (* TickCycle heavy — pushes many cycle boundaries. *)
      Staking_generator.genopt_tick_cycle env sigma;
      Staking_generator.genopt_tick_cycle env sigma;
      Staking_generator.genopt_tick_cycle env sigma;
      (* Finalize + Denounce (subject to same guards as baseline). *)
      Staking_generator.genopt_finalize env cycle sigma;
      Staking_generator.genopt_denounce_val env cycle sigma;
      Staking_generator.genopt_denounce_val env cycle sigma;
      (* Fallback: standard ops so the scenario does not stall. *)
      Staking_generator.genopt_self_stake env sigma;
      Staking_generator.genopt_external_stake env sigma;
    ]

(** Differential-biased step list generator.  Uses [apply_step] to keep
    sigma in lock-step with the symbolic model.  Stage A+C (2026-04-30):
    threads cycle through the recursion. *)
let gen_differential_steps (env : env) (cycle0 : StakingModel.Cycle.t)
    (sigma : StakingModel.staking_state) (size : int) : step list QCheck2.Gen.t
    =
  let rec inner (n : StakingModel.network_state) size rand =
    if size <= 0 then []
    else
      let sigma_n = StakingModel.net_lookup baker_addr n in
      let cycle_n = n.StakingModel.current_cycle in
      let s_opt =
        QCheck2.Gen.generate1
          ~rand
          (genopt_differential_step env cycle_n sigma_n)
      in
      match s_opt with
      | None -> []
      | Some s ->
          let n' = SymbolicMachine.apply_step env n s in
          s :: inner n' (size - 1) rand
  in
  let n0 =
    StakingModel.net_update
      baker_addr
      sigma
      {
        StakingModel.bakers = [];
        current_cycle = cycle0;
        net_selection = [];
        net_consensus = [];
      }
  in
  QCheck2.Gen.make_primitive
    ~gen:(inner n0 size)
    ~shrink:Staking_generator.shrink_list

(* =========================================================================
   Fixed differential scenarios — each tests a specific divergence class
   ========================================================================= *)

(** Safely append [s] to [acc] after re-validating against [n].
    Invalid steps (guard → None) are silently dropped: the scenario is
    a best-effort sequence; skipped steps would only reduce coverage, not
    cause a test failure.

    Stage A+C (2026-04-30): operates on a [network_state] (not a per-baker
    sigma) so the network's [current_cycle] is tracked through TickCycle
    bumps.  Scenarios that read what was [sigma.stk_cycle] now read
    [n.current_cycle]; scenarios that read fields off a specific pool
    (e.g. [stk_initial_frz]) project via [net_lookup baker_addr n]. *)
let try_step (env : env) (n : StakingModel.network_state) acc s =
  try
    let n' = SymbolicMachine.apply_step env n s in
    (n', acc @ [s])
  with _ -> (n, acc)

(** [E1] External round-trip: stake → wait past snapshot → unstake same amount
    → wait past finalize → Finalize.  Verifies that pseudotoken round-trip
    matches the protocol's Tez_repr arithmetic to the mutez. *)
let scenario_external_round_trip (env : env)
    (n0 : StakingModel.network_state) : step list =
  let d = env.params.d and r = env.params.r in
  let _sigma, steps =
    List.fold_left
      (fun (s, acc) step -> try_step env s acc step)
      (n0, [])
      ([ExternalStake (0, 100_000_000)]
      @ Stdlib.List.init (d + 1) (fun _ -> TickCycle)
      @ [ExternalUnstake (0, 100_000_000)]
      @ Stdlib.List.init (d + r + 1) (fun _ -> TickCycle)
      @ [Finalize])
  in
  steps

(** [A1] Dust stream: many 1-mutez operations with occasional TickCycle.
    Forces pseudotoken mint/redeem to cope with rounding repeatedly. *)
let scenario_dust_stream (env : env) (n0 : StakingModel.network_state) :
    step list =
  let ops =
    [
      ExternalStake (0, 1);
      SelfStake 1;
      ExternalStake (0, 2);
      TickCycle;
      ExternalUnstake (0, 1);
      SelfStake 1;
      ExternalStake (0, 1);
      TickCycle;
      SelfStake 1;
      ExternalUnstake (0, 1);
      TickCycle;
      ExternalStake (0, 1);
    ]
  in
  let _sigma, steps =
    List.fold_left
      (fun (s, acc) step -> try_step env s acc step)
      (n0, [])
      ops
  in
  steps

(** [B2] TickCycle barrage: many consecutive TickCycles.  A phantom state
    change (model drifting without corresponding protocol change) would
    be caught by [check_projection] after each one. *)
let scenario_tick_barrage (env : env) (n0 : StakingModel.network_state) :
    step list =
  let ops = Stdlib.List.init 8 (fun _ -> TickCycle) in
  let _sigma, steps =
    List.fold_left
      (fun (s, acc) step -> try_step env s acc step)
      (n0, [])
      ops
  in
  steps

(** [D] Boundary self-stake: drop baker's self-stake until it is just above
    [baking_safe_minimum_mutez], then TickCycle.  Baker must retain enough
    rights to bake subsequent blocks in the two-baker setup. *)
let scenario_boundary_minimal (env : env) (n0 : StakingModel.network_state)
    : step list =
  let open StakingModel in
  let sigma0 = net_lookup baker_addr n0 in
  let self0 = sigma0.stk_self_stake in
  let drop =
    Mutez.to_int Mutez.(self0 - baking_safe_minimum_mutez) - 500_000_000
  in
  let ops =
    if drop <= 0 then [TickCycle]
    else
      [SelfUnstake drop; TickCycle; TickCycle; SelfStake 1_000_000; TickCycle]
  in
  let _sigma, steps =
    List.fold_left
      (fun (s, acc) step -> try_step env s acc step)
      (n0, [])
      ops
  in
  steps

(** [C4/E2] Drop baker's self-stake to just above [baking_safe_minimum_mutez]
    (slot-reliability floor, ~15B), tick past the d-cycle snapshot delay, then
    Denounce the cycle whose snapshot is now recorded, and drain via more
    TickCycles.  Verifies that the slash lockstep against the protocol still
    holds after many state changes.

    Post-Zarith (2026-04-21): arithmetic is arbitrary-precision inside the
    extracted model, so no overflow pre-check is needed.  The Denounce is
    still guarded on [stk_initial_frz[m] > 0] to avoid a no-op slash. *)
let scenario_slash_with_drain (env : env) (n0 : StakingModel.network_state)
    : step list =
  let open StakingModel in
  let sigma0 = net_lookup baker_addr n0 in
  let self0 = sigma0.stk_self_stake in
  let d = env.params.d in
  let target = Mutez.(baking_safe_minimum_mutez + of_int 500_000_000) in
  let drop = Mutez.to_int Mutez.(self0 - target) in
  if drop <= 0 then []
  else
    let tick_to_snapshot = Stdlib.List.init d (fun _ -> TickCycle) in
    let preamble = [SelfUnstake drop] @ tick_to_snapshot in
    let n1, acc1 =
      List.fold_left
        (fun (s, acc) step -> try_step env s acc step)
        (n0, [])
        preamble
    in
    let cycle1 = n1.current_cycle in
    let pool1 = net_lookup baker_addr n1 in
    let has_snapshot =
      Mutez.(cmap_get_tez cycle1 pool1.stk_initial_frz > zero)
    in
    let follow_up =
      if has_snapshot then
        [Denounce (Cycle.to_int cycle1); TickCycle; TickCycle]
      else [TickCycle; TickCycle]
    in
    let _n, steps =
      List.fold_left
        (fun (s, acc) step -> try_step env s acc step)
        (n1, acc1)
        follow_up
    in
    steps

(** [B3] Exact finalize maturity: unstake → exactly d+r TickCycles → Finalize.
    The request becomes matured at cycle c + d + r (inclusive).  A single
    cycle short (B4) would leave it un-matured and Finalize is a no-op. *)
let scenario_finalize_maturity_exact (env : env)
    (n0 : StakingModel.network_state) : step list =
  let d = env.params.d and r = env.params.r in
  let ops =
    [ExternalStake (0, 200_000_000)]
    @ Stdlib.List.init (d + 1) (fun _ -> TickCycle)
    @ [ExternalUnstake (0, 50_000_000)]
    @ Stdlib.List.init (d + r) (fun _ -> TickCycle)
    @ [Finalize]
  in
  let _sigma, steps =
    List.fold_left
      (fun (s, acc) step -> try_step env s acc step)
      (n0, [])
      ops
  in
  steps

(** [B4] One cycle short of maturity: unstake → d+r-1 TickCycles → Finalize.
    Finalize must be a no-op — the model's [matured] filter returns empty
    and the protocol's entrypoint returns without movement.  Any drift here
    would manifest as a projection mismatch. *)
let scenario_finalize_maturity_short (env : env)
    (n0 : StakingModel.network_state) : step list =
  let d = env.params.d and r = env.params.r in
  let ops =
    [ExternalStake (0, 200_000_000)]
    @ Stdlib.List.init (d + 1) (fun _ -> TickCycle)
    @ [ExternalUnstake (0, 50_000_000)]
    @ Stdlib.List.init (d + r - 1) (fun _ -> TickCycle)
    @ [Finalize]
  in
  let _sigma, steps =
    List.fold_left
      (fun (s, acc) step -> try_step env s acc step)
      (n0, [])
      ops
  in
  steps

(** [E2] Stake-then-unstake share round-trip: precision check.  If the
    model and protocol differ in pseudotoken rounding, the final staked
    amount would drift from the initial. *)
let scenario_share_round_trip (env : env) (n0 : StakingModel.network_state)
    : step list =
  let d = env.params.d in
  let ops =
    [ExternalStake (0, 137_000_000)]
    @ Stdlib.List.init (d + 1) (fun _ -> TickCycle)
    @ [ExternalUnstake (0, 137_000_000)]
    @ Stdlib.List.init (d + 1) (fun _ -> TickCycle)
    @ [ExternalStake (0, 137_000_000)]
    @ [TickCycle]
  in
  let _sigma, steps =
    List.fold_left
      (fun (s, acc) step -> try_step env s acc step)
      (n0, [])
      ops
  in
  steps

(** [B1] Stake directly before TickCycle: the snapshot taken at
    cycle-end must include the just-added stake.  Any off-by-one timing
    between model and protocol surfaces as a frozen-deposit mismatch. *)
let scenario_stake_before_cycle (env : env)
    (n0 : StakingModel.network_state) : step list =
  let d = env.params.d in
  let ops =
    [ExternalStake (0, 300_000_000); TickCycle]
    @ [SelfStake 10_000_000; TickCycle]
    @ [ExternalStake (0, 50_000_000); TickCycle]
    @ Stdlib.List.init (d - 2) (fun _ -> TickCycle)
    @ [ExternalUnstake (0, 100_000_000); TickCycle]
  in
  let _sigma, steps =
    List.fold_left
      (fun (s, acc) step -> try_step env s acc step)
      (n0, [])
      ops
  in
  steps

(** [Multi-unstake interleaved Finalize]: several unstakes across cycles
    create multiple matured entries; a single Finalize must drain them all
    in lockstep with the protocol's finalize_unstake entrypoint. *)
let scenario_multi_unstake_finalize (env : env)
    (n0 : StakingModel.network_state) : step list =
  let d = env.params.d and r = env.params.r in
  let ops =
    [ExternalStake (0, 400_000_000)]
    @ [TickCycle]
    @ [ExternalUnstake (0, 30_000_000)]
    @ [TickCycle]
    @ [ExternalUnstake (0, 40_000_000)]
    @ [TickCycle]
    @ [ExternalUnstake (0, 50_000_000)]
    @ Stdlib.List.init (d + r) (fun _ -> TickCycle)
    @ [Finalize]
  in
  let _sigma, steps =
    List.fold_left
      (fun (s, acc) step -> try_step env s acc step)
      (n0, [])
      ops
  in
  steps

(** [Multi-staker interleaved stakes] — A.3 Session 3 (2026-04-23).

    Exercises the multi-staker dimension through ValidationMachine: starts
    from [build]'s N-staker environment (staker 0 delegated + pre-staked
    at bootstrap; staker 1 funded but un-delegated), registers staker 1
    via T8, then interleaves ExternalStake / ExternalUnstake on both
    stakers across TickCycles.  Lockstep conformance implies:
    - Model's per-staker pseudotoken ledger stays in sync with proto's
      [Storage.Contract.Staking_pseudotoken] balances (any mismatch would
      accumulate into [stk_total_shares] drift and trip projection on
      the next step).
    - C6 (share-supply conservation) holds under multi-staker interleaving.
    - T8 idempotence against the proto-side bootstrap delegation of
      staker 0 (re-setting an already-present delegation is a no-op). *)
let scenario_multi_staker_interleaved (env : env)
    (n0 : StakingModel.network_state) : step list =
  let d = env.params.d and r = env.params.r in
  let ops =
    [
      SetDelegate (1, 0) (* staker 1 joins the baker *);
      ExternalStake (1, 60_000_000);
      TickCycle;
      ExternalStake (0, 40_000_000);
      ExternalStake (1, 25_000_000);
      TickCycle;
      ExternalUnstake (0, 30_000_000);
      ExternalUnstake (1, 20_000_000);
    ]
    @ Stdlib.List.init (d + r) (fun _ -> TickCycle)
    @ [Finalize]
  in
  let _sigma, steps =
    List.fold_left
      (fun (s, acc) step -> try_step env s acc step)
      (n0, [])
      ops
  in
  steps

(** [S6] Pro-rata slash across two stakers (UNCOVERED_EDGE_CASES Tier 2,
    unblocked by A.3 multi-staker — 2026-04-23).

    Two stakers both hold non-trivial share balances when a Denounce fires.
    Pre-slash:  ledger = [(s0, b0); (s1, b1)], sf = sf_pre.
    Post-slash: ledger unchanged (slash reduces tez, not shares), but
                stk_staked_frozen has dropped — exchange rate decreased
                pro-rata across both stakers.

    Targets P2 (share supply conservation) and the per-staker projection
    added in session 18: failure modes — proto attributing the slash tez
    loss disproportionately to one staker's bucket, or shares being
    burned on slash (they must not be) — would surface as a mismatch on
    `stk_ledger[addr_i]` after the Denounce step.

    The ValidationMachine's [check_projection] enforces lockstep at each
    step; this scenario just constructs a step list that drives the
    two-staker Denounce configuration into existence. *)
let scenario_s6_multi_staker_slash (env : env)
    (n0 : StakingModel.network_state) : step list =
  let open StakingModel in
  let sigma0 = net_lookup baker_addr n0 in
  let self0 = sigma0.stk_self_stake in
  let d = env.params.d in
  (* Drop baker's self-stake to the safe-minimum floor, mirroring
     [scenario_slash_with_drain]: keeps baker eligible to bake Denounce
     forks while maximising the snapshot signal. *)
  let target = Mutez.(baking_safe_minimum_mutez + of_int 500_000_000) in
  let drop = Mutez.to_int Mutez.(self0 - target) in
  if drop <= 0 then []
  else
    let preamble =
      (* Staker 0 is pre-delegated + pre-staked at genesis.  Staker 1
         joins explicitly; both top up before the snapshot. *)
      [
        SetDelegate (1, 0);
        ExternalStake (1, 100_000_000);
        ExternalStake (0, 50_000_000);
        SelfUnstake drop;
      ]
      @ Stdlib.List.init d (fun _ -> TickCycle)
    in
    let n1, acc1 =
      List.fold_left
        (fun (s, acc) step -> try_step env s acc step)
        (n0, [])
        preamble
    in
    let cycle1 = n1.current_cycle in
    let pool1 = net_lookup baker_addr n1 in
    let has_snapshot =
      Mutez.(cmap_get_tez cycle1 pool1.stk_initial_frz > zero)
    in
    let follow_up =
      if has_snapshot then
        [Denounce (Cycle.to_int cycle1); TickCycle; TickCycle]
      else [TickCycle; TickCycle]
    in
    let _n, steps =
      List.fold_left
        (fun (s, acc) step -> try_step env s acc step)
        (n1, acc1)
        follow_up
    in
    steps

(** [S7] Two stakers; after a slash, one ChangeDelegates and the other
    stays — then the remaining staker is the last redeemer
    (UNCOVERED_EDGE_CASES Tier 2; S1's multi-staker generalisation).

    Exercises P5 (last-redeemer exactness) after the baker is perturbed by
    both a slash AND a per-staker T7 exit.  The exiting staker burns
    their entire share balance; the remaining staker becomes the sole
    share holder, and a full unstake by them should clear the external
    frozen tez exactly — [redeem(u, L, u) = L] per P5.

    Failure modes this pins:
    - Per-staker projection desyncs at the ChangeDelegate step (model
      burns shares in one slot, proto burns them in another).
    - The slash_hist deduction for the exiting staker's queued request
      at Finalize time applies differently in model vs proto.
    - The remaining staker's redemption rate after T7 diverges because
      model's [do_change_delegate] updates [stk_total_shares] in a
      different order than proto's implicit unstake. *)
let scenario_s7_change_delegate_after_slash (env : env)
    (n0 : StakingModel.network_state) : step list =
  let open StakingModel in
  let sigma0 = net_lookup baker_addr n0 in
  let self0 = sigma0.stk_self_stake in
  let d = env.params.d and r = env.params.r in
  let target = Mutez.(baking_safe_minimum_mutez + of_int 500_000_000) in
  let drop = Mutez.to_int Mutez.(self0 - target) in
  if drop <= 0 then []
  else
    let preamble =
      [
        SetDelegate (1, 0);
        ExternalStake (1, 200_000_000);
        ExternalStake (0, 50_000_000);
        SelfUnstake drop;
      ]
      @ Stdlib.List.init d (fun _ -> TickCycle)
    in
    let n1, acc1 =
      List.fold_left
        (fun (s, acc) step -> try_step env s acc step)
        (n0, [])
        preamble
    in
    let cycle1 = n1.current_cycle in
    let pool1 = net_lookup baker_addr n1 in
    let has_snapshot =
      Mutez.(cmap_get_tez cycle1 pool1.stk_initial_frz > zero)
    in
    let post_slash =
      if has_snapshot then
        [
          Denounce (Cycle.to_int cycle1);
          TickCycle;
          TickCycle;
          (* Staker 1 exits post-slash: burns all shares, queues a
             (partially-slashed) unstake.  This is the pivot that tests P5
             for the remaining staker. *)
          ChangeDelegate 1;
          TickCycle;
        ]
      else [TickCycle; TickCycle]
    in
    let n2, acc2 =
      List.fold_left
        (fun (s, acc) step -> try_step env s acc step)
        (n1, acc1)
        post_slash
    in
    let pool2 = net_lookup baker_addr n2 in
    (* Staker 0 is now the last redeemer.  Unstake everything the
       remaining share balance converts to at the post-slash exchange
       rate, then mature and finalise. *)
    let bal0 = staker_lookup (nth_staker_addr 0) pool2.stk_ledger in
    let tau_tez =
      if Shares.(bal0 <= zero) then 0
      else
        let sf = pool2.stk_staked_frozen in
        let ts = pool2.stk_total_shares in
        Mutez.to_int (do_redeem bal0 sf ts)
    in
    let tail =
      if tau_tez <= 0 then Stdlib.List.init (d + r) (fun _ -> TickCycle)
      else
        [ExternalUnstake (0, tau_tez)]
        @ Stdlib.List.init (d + r) (fun _ -> TickCycle)
        @ [Finalize]
    in
    let _n, steps =
      List.fold_left
        (fun (s, acc) step -> try_step env s acc step)
        (n2, acc2)
        tail
    in
    steps

(** [S9] Dust + whale staker under slash (UNCOVERED_EDGE_CASES Tier 2).

    Stake-size asymmetry: staker 0 contributes ~1B mutez, staker 1
    contributes 1 mutez (dust).  The dust staker gets 1 pseudotoken
    share (1:1 boot rate on fresh addition).  Then a Denounce slashes
    the baker.  P2 (share supply conservation) must hold across the
    slash; when both stakers try to redeem, the dust staker's share
    converts back to tez via floor rounding: redeem(1, L_post, S_post)
    may round to 0, which is the intended rounding-disadvantages-
    unstaker behaviour documented in StakingSpec.tex §T2.

    The scenario does not unstake here (the redemption boundary is
    implicitly pinned by [check_projection]'s per-staker pseudotoken
    balance equality — if dust-staker's share attribution diverged
    from proto, the mismatch would surface at any ensuing step).
    Keeping the scenario short reduces cycle-budget risk. *)
let scenario_s9_dust_and_whale (env : env) (n0 : StakingModel.network_state)
    : step list =
  let open StakingModel in
  let sigma0 = net_lookup baker_addr n0 in
  let self0 = sigma0.stk_self_stake in
  let d = env.params.d in
  let target = Mutez.(baking_safe_minimum_mutez + of_int 500_000_000) in
  let drop = Mutez.to_int Mutez.(self0 - target) in
  if drop <= 0 then []
  else
    let preamble =
      [
        SetDelegate (1, 0);
        ExternalStake (0, 1_000_000_000) (* whale: 1B mutez *);
        ExternalStake (1, 1) (* dust: 1 mutez → 1 share *);
        SelfUnstake drop;
      ]
      @ Stdlib.List.init d (fun _ -> TickCycle)
    in
    let n1, acc1 =
      List.fold_left
        (fun (s, acc) step -> try_step env s acc step)
        (n0, [])
        preamble
    in
    let cycle1 = n1.current_cycle in
    let pool1 = net_lookup baker_addr n1 in
    let has_snapshot =
      Mutez.(cmap_get_tez cycle1 pool1.stk_initial_frz > zero)
    in
    let follow_up =
      if has_snapshot then
        [Denounce (Cycle.to_int cycle1); TickCycle; TickCycle]
      else [TickCycle; TickCycle]
    in
    let _n, steps =
      List.fold_left
        (fun (s, acc) step -> try_step env s acc step)
        (n1, acc1)
        follow_up
    in
    steps

(** [B.2 / S10] Stake-in-same-cycle-as-Denounce with the Denounce
    targeting the current cycle (UNCOVERED_EDGE_CASES Tier 3 — cycle-
    boundary timing).

    The original S10 shape ("Denounce the cycle that just closed") is
    expressible in proto (chain history provides past-cycle evidence)
    but NOT in this harness, which constructs fresh fork-blocks at the
    current block level — the harness cannot denounce a past cycle.
    We pin a nearby boundary instead: stake added at the SAME cycle
    as the Denounce, then TickCycle closes the cycle and the slash
    applies on the snapshot that MUST include the late stake.

    If proto's snapshot ordering had the ExternalStake excluded from
    cycle c's `initial_frz` snapshot (e.g., captured at cycle-start
    instead of cycle-end), the slash at TickCycle would under-deduct
    relative to the model.  Lockstep projection would surface the
    mismatch on `stk_staked_frozen` or per-staker ledger after the
    slash applies. *)
let scenario_b2_stake_then_denounce_same_cycle (env : env)
    (n0 : StakingModel.network_state) : step list =
  let open StakingModel in
  let sigma0 = net_lookup baker_addr n0 in
  let self0 = sigma0.stk_self_stake in
  let d = env.params.d in
  let target = Mutez.(baking_safe_minimum_mutez + of_int 500_000_000) in
  let drop = Mutez.to_int Mutez.(self0 - target) in
  if drop <= 0 then []
  else
    let preamble =
      [SelfUnstake drop] @ Stdlib.List.init d (fun _ -> TickCycle)
    in
    let n1, acc1 =
      List.fold_left
        (fun (s, acc) step -> try_step env s acc step)
        (n0, [])
        preamble
    in
    let cycle1 = n1.current_cycle in
    let pool1 = net_lookup baker_addr n1 in
    (* At cycle c with snapshots warmed up, add late-cycle stake then
       Denounce the current cycle BEFORE TickCycle closes it, so the
       Denounce targets cycle c and proto builds evidence at c's
       levels.  The ExternalStake earlier in c must be reflected in
       c's final snapshot for the slash to deduct the correct total. *)
    let has_snapshot =
      Mutez.(cmap_get_tez cycle1 pool1.stk_initial_frz > zero)
    in
    let follow_up =
      if has_snapshot then
        [
          ExternalStake (0, 150_000_000);
          Denounce (Cycle.to_int cycle1);
          TickCycle;
          TickCycle;
        ]
      else [TickCycle; TickCycle]
    in
    let _n, steps =
      List.fold_left
        (fun (s, acc) step -> try_step env s acc step)
        (n1, acc1)
        follow_up
    in
    steps

(** All fixed scenarios, tagged with a label for test reporting. *)
let all_scenarios :
    (string * (env -> StakingModel.network_state -> step list)) list =
  [
    ("external_round_trip", scenario_external_round_trip);
    ("dust_stream", scenario_dust_stream);
    ("tick_barrage", scenario_tick_barrage);
    ("boundary_minimal", scenario_boundary_minimal);
    ("slash_with_drain", scenario_slash_with_drain);
    ("finalize_maturity_exact", scenario_finalize_maturity_exact);
    ("finalize_maturity_short", scenario_finalize_maturity_short);
    ("share_round_trip", scenario_share_round_trip);
    ("stake_before_cycle", scenario_stake_before_cycle);
    ("multi_unstake_finalize", scenario_multi_unstake_finalize);
    ("multi_staker_interleaved", scenario_multi_staker_interleaved);
    ("s6_multi_staker_slash", scenario_s6_multi_staker_slash);
    ("s7_change_delegate_after_slash", scenario_s7_change_delegate_after_slash);
    ("s9_dust_and_whale", scenario_s9_dust_and_whale);
    ( "b2_stake_then_denounce_same_cycle",
      scenario_b2_stake_then_denounce_same_cycle );
  ]
