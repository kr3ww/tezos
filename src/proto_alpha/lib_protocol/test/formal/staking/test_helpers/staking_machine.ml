(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Staking machine: SymbolicMachine (extracted model) + ConcreteMachine
    (Block.bake) + ValidationMachine (lockstep comparison).

    Scope v4: baker self-stake + one external staker + TickCycle + Finalize +
    Denounce (concrete in ValidationMachine) + ChangeDelegate (symbolic only).

    Two bootstrap bakers are used: [baker] performs staking operations and can
    be forbidden after Denounce; [second_baker] bakes blocks when [baker] is
    forbidden.

    Concrete Denounce: when Denounce fires in the ValidationMachine the machine
    creates two blocks from the same parent (fork_a with a dummy 1-mutez
    self-transfer, fork_b empty), orders their headers by hash, and submits
    an [Op.double_baking] for the current baker using second_baker as the
    block proposer.  After Denounce, all subsequent concrete steps bake with
    second_baker_pkh (baker_pkh is forbidden).

    ChangeDelegate is symbolic-only (SymbolicMachine + gen_steps_sym) because
    after undelegation the staker is no longer in the baker's state and
    subsequent ExternalStake would diverge.

    Projection checked after every ValidationMachine step: stk_self_stake,
    stk_staked_frozen, stk_total_shares. *)

open Protocol
open Alpha_context

(* =========================================================================
   Model addresses
   ========================================================================= *)

let baker_addr : StakingModel.address = [1]

(* Finding 7e (2026-05-05): extended to 4 bakers so that one denunciation
   loses ~17/67 ≈ 25% of attestation slots, leaving 50 ≥ 45 (the
   consensus_threshold_size = committee × 2/3 + 1).  3-baker setups had
   each baker holding ~33% of slots, so denouncing one dropped to 42 ≤ 45
   and the block failed validation with "Wrong number of attestations". *)

(** Per-baker model addresses (Phase 6.2, session 33d).  baker_0
    keeps the legacy [baker_addr = [1]]; new baker indices use
    addresses chosen to not collide with [staker_addrs] ([2], [3],
    [4]) or each other. *)
let baker_addrs : StakingModel.address list = [[1]; [10]; [11]; [12]]

let nth_baker_addr (b : int) : StakingModel.address =
  Stdlib.List.nth baker_addrs b

(** A.3 Session 3 (2026-04-23) — multi-staker harness.
    [staker_addrs] is the ordered list of external staker addresses; the
    harness provisions one concrete protocol account per entry.  The
    existing single-staker call sites use [staker_addr] (alias for the
    head), keeping pre-A.3 scenarios working without edits; new multi-
    staker scenarios index into [staker_addrs] explicitly.  N=2 by default
    (mirrors proto's [test_pseudotokens_roundings] shape); extending to
    N>2 only requires adding entries here. *)
let staker_addrs : StakingModel.address list = [[2]; [3]; [4]]

let n_stakers = List.length staker_addrs

let nth_staker_addr (i : int) : StakingModel.address =
  Stdlib.List.nth staker_addrs i

let staker_addr : StakingModel.address = nth_staker_addr 0

(* =========================================================================
   Protocol constants for the test suite
   ========================================================================= *)

(** Zero-issuance test constants so that baking blocks does not change
    frozen balances. *)
let test_constants =
  {
    Default_parameters.constants_test with
    issuance_weights =
      {
        Default_parameters.constants_test.issuance_weights with
        base_total_issued_per_minute = Tez.zero;
      };
    consensus_threshold_size = 0;
    origination_size = 0;
  }

(** Mandate A.1 sidecar: same as [test_constants] but sets proto's
    double-baking slash percentage to 100 % so that it stays in sync
    with [params_pdb100.p_db].  Without this, the harness feeds model
    at p_db = 100 % (= 10000 in [Pct.t]'s 0.01% precision after
    Finding 7m closure, session 59) but proto at the default p_db = 5 %
    (see [default_parameters.ml:383]), producing a spurious divergence
    that is NOT a spec-vs-proto gap. *)
let test_constants_pdb100 =
  {
    test_constants with
    percentage_of_frozen_deposits_slashed_per_double_baking = Percentage.p100;
  }

(** S12 fixture (session 55, 2026-05-05): same as [test_constants] but
    sets proto's double-baking slash percentage to 0 % so a Denounce
    produces a [(m, 0)] entry in [stk_pending].  Exercises the
    [apply_one_pending] no-op slash path at the [snd mp = 0] boundary
    where [apply_one_pending_wf] requires [0 ≤ snd mp]. *)
let test_constants_pdb0 =
  {
    test_constants with
    percentage_of_frozen_deposits_slashed_per_double_baking = Percentage.p0;
  }

(** Phase 6.6.1 (session 33g) helper: derive [issuance_weights]
    facade record from a Tezos protocol [Constants_parametric_repr.t]
    so the spec's [per_block_baker_reward] can be invoked directly
    on the harness's test_constants.  Folds the
    seed-nonce-revelation, VDF, and DAL weights into [iw_other_weights_sum]
    (out of staking-spec scope but contribute to the normalisation
    denominator). *)
let issuance_weights_of_constants (csts : Constants.Parametric.t) :
    StakingModel.issuance_weights =
  let iw = csts.issuance_weights in
  {
    StakingModel.iw_base_total_issued_per_minute =
      StakingModel.Mutez.of_int
        (Tez.to_mutez iw.base_total_issued_per_minute |> Int64.to_int);
    iw_baking_reward_fixed_portion_weight =
      iw.baking_reward_fixed_portion_weight;
    iw_baking_reward_bonus_weight = iw.baking_reward_bonus_weight;
    iw_attesting_reward_weight = iw.attesting_reward_weight;
    iw_other_weights_sum =
      (iw.seed_nonce_revelation_tip_weight + iw.vdf_revelation_tip_weight
      + if csts.dal.incentives_enable then iw.dal_rewards_weight else 0);
  }

(** Phase 6.6.1: aggregate per-block reward issuance (proposer +
    attesters) under the given test constants, AI coefficient 1/1.
    Returns 0 under zero-issuance [test_constants].  This is the TOTAL
    issuance per block; it is NOT what an individual baker receives. *)
let per_block_baker_reward_for (csts : Constants.Parametric.t) :
    StakingModel.Mutez.t =
  let w = issuance_weights_of_constants csts in
  let block_delay_seconds =
    Period.to_seconds csts.minimal_block_delay |> Int64.to_int
  in
  StakingModel.per_block_baker_reward
    w
    block_delay_seconds
    ~ai_coeff_num:1
    ~ai_coeff_den:1

(** Phase 6.6.6 (2026-05-01): per-block reward credited specifically
    to the block PROPOSER, including the bonus term gated by the
    [slots_attested / committee_size] ratio.

    Pre-6.6.6 returned only [fixed_portion] (correct under
    [consensus_threshold_size = 0]).  Path M's mainnet-equivalent
    threshold + full attestation injection on every block makes
    [slots_attested = committee_size] every block, so proto pays
    [fixed + full_bonus] per block.  Closes the −3853 mutez residual
    on the Phase 6.4 reproducer.

    AI coefficient defaults to 1/1; live coefficient passed from
    [query_ai_coefficient].  [slots_attested]/[committee_size] are
    queried from proto by the caller (see [inject_block_reward]). *)
let per_block_proposer_reward_for ?(ai_coeff_num = 1) ?(ai_coeff_den = 1)
    ~(slots_attested : int) ~(committee_size : int)
    (csts : Constants.Parametric.t) : StakingModel.Mutez.t =
  let w = issuance_weights_of_constants csts in
  let block_delay_seconds =
    Period.to_seconds csts.minimal_block_delay |> Int64.to_int
  in
  StakingModel.per_block_proposer_reward
    w
    block_delay_seconds
    ~ai_coeff_num
    ~ai_coeff_den
    ~slots_attested
    ~committee_size

(** Phase 7 follow-up (session 42, 2026-05-04): per-pot wrappers
    mirroring proto's two distinct [Token.transfer] invocations per
    block ([Baking_rewards] for fixed, [Baking_bonuses] for bonus).
    Used by [inject_block_reward]'s per-pot split — each pot is fed
    through [do_reward_net] separately so the spec's [ceil_div]
    rounding in [do_reward_split] fires once per pot, matching
    proto's per-pot rounding semantics. *)
let per_block_fixed_reward_for ?(ai_coeff_num = 1) ?(ai_coeff_den = 1)
    (csts : Constants.Parametric.t) : StakingModel.Mutez.t =
  let w = issuance_weights_of_constants csts in
  let block_delay_seconds =
    Period.to_seconds csts.minimal_block_delay |> Int64.to_int
  in
  StakingModel.per_block_fixed_reward
    w
    block_delay_seconds
    ~ai_coeff_num
    ~ai_coeff_den

let per_block_bonus_reward_for ?(ai_coeff_num = 1) ?(ai_coeff_den = 1)
    ~(slots_attested : int) ~(committee_size : int)
    (csts : Constants.Parametric.t) : StakingModel.Mutez.t =
  let w = issuance_weights_of_constants csts in
  let block_delay_seconds =
    Period.to_seconds csts.minimal_block_delay |> Int64.to_int
  in
  StakingModel.per_block_bonus_reward
    w
    block_delay_seconds
    ~ai_coeff_num
    ~ai_coeff_den
    ~slots_attested
    ~committee_size

(** Phase 6.6.3.b (session 33j): query proto's live AI coefficient
    for the block's current cycle via
    [Delegate.Rewards.For_RPC.get_reward_coeff].  Converts the [Q.t]
    rational result to an [(int, int)] pair for passing to the spec's
    [per_block_proposer_reward_for ~ai_coeff_num ~ai_coeff_den].

    This is "proto-as-oracle for the AI rate" — the spec's reward
    distribution semantics ([do_reward_net]) is exercised, but the
    rate itself is borrowed from proto.

    Path K (2026-05-01): the AI coefficient for the block whose proposer
    reward we are about to inject must be queried from the PARENT block's
    context — the state in which proto's [apply_block_full] BEGAN.  Using
    [Context.get_alpha_ctxt (B blk_self)] returns a ctxt whose
    [current_level.cycle] is one ahead of [Block.current_cycle blk_self]
    (predecessor convention).  At the cycle-boundary block this causes
    [check_determined_cycle] (in [adaptive_issuance_storage]) to reject
    [cycle = K] with [Undetermined_issuance_coeff_for_cycle], silently
    falling back to [Q.one] and inflating spec [rho] by the inverse AI
    coefficient (~64× under [test_constants_with_issuance]).  Observed
    empirically as a +245K mutez over-credit on a single block in the
    Phase 6.4 reproducer (line 29 of trace, 2026-05-01).

    Using the parent block's ctxt: [ctxt_cycle = blk_parent.next.cycle =
    blk_self.cycle], so [check_determined_cycle blk_self.cycle] passes. *)
let query_ai_coefficient_proto ?(parent : Block.t option = None) (blk : Block.t)
    : Q.t tzresult Lwt.t =
  let open Lwt_result_syntax in
  let ctxt_blk = Option.value parent ~default:blk in
  let* ctxt = Context.get_alpha_ctxt (B ctxt_blk) in
  let cycle = Block.current_cycle blk in
  let*! q_res = Delegate.Rewards.For_RPC.get_reward_coeff ctxt ~cycle in
  match Environment.wrap_tzresult q_res with
  | Ok q -> return q
  | Error _ ->
      (* AI not activated for this cycle yet → coefficient is 1/1. *)
      (match Sys.getenv_opt "STAKING_PHASE64_TRACE" with
      | Some ("1" | "true") ->
          Format.eprintf
            "[AI fallback] cycle=%a For_RPC.get_reward_coeff returned Error → \
             Q.one (probable spec/proto skew)@."
            Cycle.pp
            cycle
      | _ -> ()) ;
      return Q.one

(** Phase 6.6.3.d: build [AdaptiveIssuance.adaptive_rewards_params]
    from a [Constants.Parametric.t].  The proto record carries
    additional fields used by the bonus computation
    ([max_bonus], [growth_rate], [center_dz], [radius_dz]) that the
    spec deliberately omits — the spec computes the without-bonus
    coefficient only (Phase 6.6.5+ will close the bonus gap). *)
let ai_params_of_constants (csts : Constants.Parametric.t) :
    AdaptiveIssuance.adaptive_rewards_params =
  let p = csts.adaptive_issuance.adaptive_rewards_params in
  {
    AdaptiveIssuance.ai_initial_period = p.initial_period;
    ai_transition_period = p.transition_period;
    ai_issuance_ratio_initial_min = p.issuance_ratio_initial_min;
    ai_issuance_ratio_initial_max = p.issuance_ratio_initial_max;
    ai_issuance_ratio_final_min = p.issuance_ratio_final_min;
    ai_issuance_ratio_final_max = p.issuance_ratio_final_max;
  }

(** Phase 6.6.3.d: compute the spec-side AI coefficient by querying
    [total_supply] and [total_frozen_stake] from proto, deriving
    [stake_ratio], and applying [AdaptiveIssuance.ai_coefficient_full]
    (static curve + post-scaling that converts the ratio into the
    per-minute multiplier matching proto's stored coefficient).

    The bonus addend is fixed to [0] — the spec does not yet model
    the path-dependent bonus computation (Phase 6.6.5 deferred).
    Under our test scenarios (stake_ratio ≪ 48 %), proto's bonus is
    also zero so the comparison holds.

    Returns [Q.one] (no AI multiplier) when the launch cycle is not
    yet activated, mirroring [query_ai_coefficient_proto].

    Phase 6.6.3.d+v fix (2026-04-27): closes the snapshot-timing
    drift flagged in the policy audit.  Previously this used
    [Context.get_total_frozen_stake (B blk)] (the LIVE current
    value); proto's [compute_and_store_reward_coeff_at_cycle_end]
    reads [Stake_storage.get_total_active_stake ctxt for_cycle] then
    [Stake_repr.get_frozen] — the SNAPSHOT at
    [for_cycle = new_cycle + modification_delay].  We now query the
    same snapshot via [Alpha_context.Stake_distribution.
    get_total_frozen_stake], so spec and proto agree on the
    [stake_ratio] input exactly. *)
let query_ai_coefficient_spec (csts : Constants.Parametric.t) (blk : Block.t) :
    Q.t tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* launch_cycle_proto =
    Context.get_adaptive_issuance_launch_cycle (B blk)
  in
  let new_cycle = Block.current_cycle blk in
  let* total_supply = Context.get_total_supply (B blk) in
  (* Per [Constants_repr.Derived.issuance_modification_delay]:
     [issuance_modification_delay = consensus_rights_delay].  Proto's
     [compute_and_store_reward_coeff_at_cycle_end] reads
     [Stake_storage.get_total_active_stake ctxt for_cycle] where
     [for_cycle = new_cycle + modification_delay]. *)
  let modification_delay = csts.consensus_rights_delay in
  let for_cycle = Cycle.add new_cycle modification_delay in
  let* alpha_ctxt = Context.get_alpha_ctxt (B blk) in
  let* total_frozen_stake =
    let open Lwt_result_wrap_syntax in
    let*@ tfs =
      Alpha_context.Stake_distribution.get_total_frozen_stake
        alpha_ctxt
        for_cycle
    in
    return tfs
  in
  let q_total_supply = Tez.to_mutez total_supply |> Q.of_int64 in
  let q_total_frozen_stake = Tez.to_mutez total_frozen_stake |> Q.of_int64 in
  let stake_ratio =
    if Q.equal q_total_supply Q.zero then Q.zero
    else Q.div q_total_frozen_stake q_total_supply
  in
  let launch_cycle_opt =
    Option.map (fun c -> Cycle.to_int32 c |> Int32.to_int) launch_cycle_proto
  in
  let new_cycle_int = Cycle.to_int32 new_cycle |> Int32.to_int in
  let params = ai_params_of_constants csts in
  match launch_cycle_opt with
  | None -> return Q.one
  | Some _ ->
      let base_total_issued_per_minute =
        Tez.to_mutez csts.issuance_weights.base_total_issued_per_minute
        |> Q.of_int64
      in
      return
        (AdaptiveIssuance.ai_coefficient_full
           ~params
           ~launch_cycle_opt
           ~new_cycle:new_cycle_int
           ~stake_ratio
           ~base_total_issued_per_minute
           ~q_total_supply
           ~bonus:Q.zero)

(** Phase 6.6.3.d (session 33l): query both the proto and spec AI
    coefficients, log the comparison once per block (only on
    divergence to avoid noise), and return proto's value as the
    rate fed to the model.

    The spec — being bonus-free — equals proto exactly under our
    test conditions (low [stake_ratio], far from the centred zone
    where [bonus = 0]).  Any diff observed here is the proto-side
    bonus contribution, recording empirically when bonus kicks in.
    Setting [STAKING_AI_DEBUG=1] forces a per-block dump. *)
let ai_debug_env =
  match Sys.getenv_opt "STAKING_AI_DEBUG" with
  | Some ("1" | "true") -> true
  | _ -> false

let query_ai_coefficient ?(parent : Block.t option = None)
    (csts : Constants.Parametric.t) (blk : Block.t) : (int * int) tzresult Lwt.t
    =
  let open Lwt_result_syntax in
  let* q_proto = query_ai_coefficient_proto ~parent blk in
  let* q_spec = query_ai_coefficient_spec csts blk in
  let diverges = not (Q.equal q_proto q_spec) in
  if diverges || ai_debug_env then
    Format.eprintf
      "[AI 6.6.3.d] cycle=%a proto=%a spec=%a%s@."
      Cycle.pp
      (Block.current_cycle blk)
      Q.pp_print
      q_proto
      Q.pp_print
      q_spec
      (if diverges then "  (diff = bonus contribution)" else "") ;
  return (Z.to_int (Q.num q_proto), Z.to_int (Q.den q_proto))

(** Mandate A.1 sidecar fixture (intentionally placed AFTER the
    reward helpers above so they reference [test_constants]
    correctly). *)
let _phase64_marker = () (* anchor for grep — comment kept *)

(** Phase 6.4 (session 33f) characterisation fixture: re-enables
    block-issuance rewards (default Tezos parameters' value) so we can
    test multi-baker lockstep under non-zero rewards.  This is the
    parameter setting under which baker_1 — when forced to bake
    replacement blocks after a Denounce on baker_0 — would accrue
    rewards into its own_frozen.  The model's [build()] only seeds
    baker_1 / baker_2 from their initial projection; if their
    own_frozen drifts from rewards while the model stays static, the
    Phase 6.3 per-baker lockstep would surface the divergence as
    "baker_1 stk_self_stake mismatch".  Used by
    [test_staking_phase64_reward_observation.ml] to either confirm
    Phase 6.3 robustness or expose a Phase 6.5 gap. *)
let test_constants_with_issuance =
  {
    test_constants with
    issuance_weights = Default_parameters.constants_test.issuance_weights;
  }

(** Path M (2026-05-01): mainnet-equivalent test constants — non-zero
    [consensus_threshold_size] so that proto's
    [distribute_attesting_rewards] actually pays rewards (instead of
    routing them to [Lost_attesting_rewards] under
    [consensus_threshold_size = 0] which causes every delegate to be
    flagged "Didn't_participate" by [record_attesting_participation]).

    With this setup the harness must inject attestations on every block
    bake so blocks meet the threshold; without attestations [Block.bake]
    would fail.  Use in conjunction with [bake_with_attestations]
    helper. *)
let test_constants_with_issuance_and_attestations =
  {
    test_constants_with_issuance with
    consensus_threshold_size =
      Default_parameters.constants_test.consensus_threshold_size;
  }

(** Genesis staked balance for each bootstrap baker under [test_constants].
    Computed as [bootstrap_initial_staked_balance] with default bootstrap
    balance (4M tez) and limit_of_delegation_over_baking=19. *)
let genesis_baker_stake_mutez : StakingModel.Mutez.t =
  Account.default_initial_staked_balance |> Tez.to_mutez |> Int64.to_int
  |> StakingModel.Mutez.of_int

(** Minimum self-stake to keep a baker in the baking rights distribution.
    Delegates with total staking balance < minimal_stake get 0 baking power;
    the sampler fails with Invalid_argument if no baker has positive power.
    Equal to test_constants.minimal_stake (inherited from constants_mainnet). *)
let minimal_stake_mutez : StakingModel.Mutez.t =
  test_constants.minimal_stake |> Tez.to_mutez |> Int64.to_int
  |> StakingModel.Mutez.of_int

(** Self-stake floor enforced by the step generators and the
    differential-scenario drop targets.  Must be high enough that
    baker_0 retains a reliable slot share against the other 6
    bootstrap bakers (each at ~1.47 T mutez baking power under the
    default 4 M tez bootstrap balance with [L = 19], [W = 3]) so
    [By_account_with_minimal_round (baker_pkh, 0)] reliably finds a
    slot at the next level for Denounce-fork construction.

    At 100 G mutez (= 100 K tez), baker_0's expected slot share is
    ≈ 8 % of the 67-slot committee → expected slots/level ≈ 5.4,
    miss-rate per level ≈ 0.3 % (computed as
    [(1 - 0.08)^67]).  Lower values (the historical 15 G mutez)
    drop baker_0 to ≈ 1.2 % share with a ~43 % miss rate per
    level — Finding 7o (2026-05-07): S7's
    `scenario_s7_change_delegate_after_slash` exposed this when
    the cycle-frame fix (Finding 7n) unblocked Denounce-step
    bakes in the differential fixed scenarios. *)
let baking_safe_minimum_mutez : StakingModel.Mutez.t =
  StakingModel.Mutez.of_int 100_000_000_000

(* =========================================================================
   Parameters and environment
   ========================================================================= *)

(** Model parameters matching the test constants above.
    d = finalize delay = consensus_rights_delay + slashing_delay + 1
        = 2 + 1 + 1 = 4.
    r = max_slashing_period = denunciation_period + slashing_delay = 1 + 1 = 2.
    rights_delay = consensus_rights_delay = 2.  Drives the
        [initial_frz] snapshot offset in [do_tick_cycle] — must match
        proto_alpha's rights-selection window (see Finding 4 resolution).
    Finalize condition: sigma.stk_cycle >= unstake_cycle + d + r = +6. *)
type params = {
  d : int;  (** finalize delay *)
  r : int;  (** slashing window (used in finalize + denounce guards) *)
  rights_delay : int;
      (** consensus_rights_delay + slashing_delay + 1 —
                                 initial_frz snapshot offset for both slashing base
                                 and unforbid check *)
  tolerable_inactivity : int;
      (** auto-deactivation threshold (Finding 4f).
                                  Maps to proto's
                                  [tolerated_inactivity_period = 2] cycles. *)
  sp : StakingModel.Pct.t;  (** max slash percent (for double attestation) *)
  p_db : StakingModel.Pct.t;  (** double-baking slash percent *)
  g : int;  (** global staking limit factor *)
  l : int;  (** per-baker staking limit (as multiplier of self-stake) *)
  w : int;  (** delegated weight *)
  k : StakingModel.Mutez.t;  (** staking cap in mutez *)
  e : StakingModel.Mutez.t;  (** baker edge (0 = all reward to stakers) *)
  delegate_staking_cap : int;
      (** Proto-side per-delegate [limit_of_staking_over_baking] fed to
          [Adaptive_issuance_helpers.set_delegate_parameters] in [build]
          step 3.  Decoupled from spec's [l] (which drives [snap_value]'s
          [F * L] cap arithmetic) so scenarios can drive proto's
          per-delegate cap to zero (= refuses external staking →
          [Staking_to_delegate_that_refuses_external_staking]) without
          breaking the model's snap_value math.  Defaults to
          [csts.limit_of_delegation_over_baking] (= [l]) for legacy
          parity. *)
  delegate_edge_billionths : int;
      (** Proto-side per-delegate [edge_of_baking_over_staking] in
          billionths (0..10^9), fed to
          [Adaptive_issuance_helpers.set_delegate_parameters] in [build]
          step 3 as [delegate_edge_billionths / 10^9].  Decoupled from
          spec's [e] (per-baker reward edge in mutez) so scenarios can
          set proto's edge while keeping spec aligned via [params_edge_max].
          Defaults to [0] (legacy behavior: stakers keep 100 % of
          rewards). *)
}

(** Convert proto's [Percentage.t] (0-100% with 0.01% precision) to the
    spec's [Pct.t].  Finding 7m closure (session 59, 2026-05-06): spec's
    [Pct.t] is now interpreted at 0.01% precision (10000 = 100%),
    matching proto's [Percentage.t] exactly.  The conversion is now an
    exact bit-for-bit reinterpretation (no floor / no rounding) for
    every canonical percentage. *)
let pct_of_percentage (p : Percentage.t) : StakingModel.Pct.t =
  let q10000 = Q.mul (Percentage.to_q p) (Q.of_int 10000) in
  StakingModel.Pct.of_int (Z.to_int (Q.to_bigint q10000))

(** Finding 7h closure (session 48, 2026-05-05): derive every model
    parameter from a proto [Constants.Parametric.t] record.  Closes the
    "[params] vs [test_constants] drift" class of harness bugs where
    the model's parameter record was constructed independently of the
    proto constants record passed to [Block.bake], allowing latent
    misalignments — most notably the Phase 6.4 reproducer's
    [params_pdb100.p_db = 100 %] (= 10000 at 0.01% precision) vs
    [test_constants_with_issuance_and_attestations
       .percentage_of_frozen_deposits_slashed_per_double_baking = 5%]
    that surfaced once Findings 7c/7e/7f/7g unblocked the cycle-11
    slash application.

    Use [params_of_constants] at every [build] call site (or omit
    [~params] entirely — [build] now derives from [~test_constants]
    automatically) so the model and proto consume the same parameter
    record by construction.

    Field-by-field mapping:
    - [d / r / rights_delay]: derived from [consensus_rights_delay] +
      [Constants_repr.denunciation_period] + [Constants_repr.
      slashing_delay] per the spec's section vars.
    - [tolerable_inactivity]: [csts.tolerated_inactivity_period].
    - [sp]: overloaded — used as P (max slash %) in [do_denounce] and
      as Sp (slashable_deposits_period) in [do_finalize].  Mapped to
      [csts.max_slashing_per_block] which is the natural P.  The Sp
      interpretation is unused by current scenarios (Double_baking
      slash uses [p_db], not the cap; iterating [c-1, c+Sp]=102
      buckets vs 12 is a no-op when buckets are zero).  Decoupling Sp
      and P into separate fields is a deferred cleanup.
    - [p_db]: [csts.percentage_of_frozen_deposits_slashed_per_double_baking].
    - [g]: [csts.adaptive_issuance.global_limit_of_staking_over_baking].
      Was hardcoded [1_000_000] (effectively disabling
      [allowed_ext]'s G×F cap); now mirrors proto's actual limit (= 9
      by default).  Current scenarios have stk_staked_frozen
      [<<] G × stk_self_stake so the cap doesn't bite.
    - [l]: [csts.limit_of_delegation_over_baking].  Was hardcoded [5];
      now derived (= 9 by default, 19 in some variants).
    - [w]: [csts.adaptive_issuance.edge_of_staking_over_delegation]
      (= 3 by default).
    - [k] (per-baker staking cap in mutez) and [e] (per-baker reward
      edge in billionths): no protocol-level counterpart — they're
      per-baker runtime config in proto.  Default to [max_int]
      (disable cap) and [Mutez.zero] (stakers keep 100% of rewards);
      override at the params-record level via record-with syntax. *)
let params_of_constants (csts : Constants.Parametric.t) : params =
  let den_period = Constants_repr.denunciation_period in
  let slash_delay = Constants_repr.slashing_delay in
  let crd = csts.consensus_rights_delay in
  {
    d = crd + den_period + slash_delay;
    r = den_period + slash_delay;
    rights_delay = crd + slash_delay + 1;
    tolerable_inactivity = csts.tolerated_inactivity_period;
    sp = pct_of_percentage csts.max_slashing_per_block;
    p_db =
      pct_of_percentage
        csts.percentage_of_frozen_deposits_slashed_per_double_baking;
    g = csts.adaptive_issuance.global_limit_of_staking_over_baking;
    l = csts.limit_of_delegation_over_baking;
    w = csts.adaptive_issuance.edge_of_staking_over_delegation;
    k = StakingModel.Mutez.of_int max_int;
    e = StakingModel.Mutez.zero;
    delegate_staking_cap = csts.limit_of_delegation_over_baking;
    delegate_edge_billionths = 0;
  }

let default_params = params_of_constants test_constants

(** Mandate A.1 fixture: 100 % double-baking slash.  Makes single-Denounce
    fully-slashed trajectories reachable so Tier-1 edge states (S2/S4/S5)
    become exercisable through existing machinery.  Post-Finding-7h:
    derived from [test_constants_pdb100] so [params_pdb100.p_db]
    automatically matches proto's slash percentage in lockstep. *)
let params_pdb100 = params_of_constants test_constants_pdb100

(** S12 fixture (session 55, 2026-05-05): 0 % double-baking slash.
    Pairs with [test_constants_pdb0] so a Denounce produces a [(m, 0)]
    pending entry that [apply_one_pending] applies as a no-op slash —
    exercises the [apply_one_pending_wf] [snd mp = 0] boundary. *)
let params_pdb0 = params_of_constants test_constants_pdb0

(** Mandate C.5 fixture (S18): baker_edge at maximum (10^9, billionths).
    Default [e = 0] means stakers keep 100 % of rewards; [e = 10^9] means
    baker takes 100 %.  Unlocks the `do_reward_split`'s non-trivial
    `edge_inc / stakers_part` arithmetic in the coverage map.

    Session 58 (2026-05-06, S18 unblock): also drives proto-side max edge
    via [delegate_edge_billionths = 10^9] so [build] step 3 calls
    [set_delegate_parameters] with the matching [Q.t] (was hardcoded
    [Q.zero], hiding the proto-side edge from every regression). *)
let params_edge_max =
  {
    default_params with
    e = StakingModel.Mutez.of_int 1_000_000_000;
    delegate_edge_billionths = 1_000_000_000;
  }

(** S15 fixture (session 58, 2026-05-06): per-delegate staking cap at zero.
    Spec rejects via [do_stake]'s [Z.eqb K 0] guard (Case 2 external
    branch); proto rejects with
    [Staking_to_delegate_that_refuses_external_staking] when
    [limit_of_staking_over_baking_millionth = 0] and [sender ≠ delegate]
    (apply.ml:385).  Symmetric rejection scenario analogous to S5.
    [delegate_staking_cap = 0] decouples proto's per-delegate cap from
    [params.l] which still drives spec's [snap_value]'s [F * L] cap. *)
let params_K0 =
  {
    default_params with
    k = StakingModel.Mutez.zero;
    delegate_staking_cap = 0;
  }

(** Fixed environment: concrete contracts + model parameters.
    [second_baker_pkh] bakes blocks when [baker_pkh] is forbidden (after
    Denounce). *)
type env = {
  baker : Contract.t;
  baker_pkh : Signature.Public_key_hash.t;
  second_baker_pkh : Signature.Public_key_hash.t;
      (** Third baker — the "different baker" target for [SetDelegate (i, 2)]
      multi-baker scenarios (Phase 6.1, session 33c).  Not used as a bake
      policy target by default; only as a delegation destination. *)
  third_baker_pkh : Signature.Public_key_hash.t;
  bakers : Contract.t list;
      (** All baker contracts in index order: [0] = primary (= [baker]),
      [1] = second_baker, [2] = third_baker.  Length 3.  Indexed access
      via [nth_baker_contract] / [nth_baker_pkh]. *)
  baker_pkhs : Signature.Public_key_hash.t list;
  stakers : Contract.t list;
      (** concrete staker accounts, length = n_stakers *)
  stakers_acct : Account.t list;  (** corresponding Account.t list *)
  params : params;
      (** Phase 6.6.2.b (session 33h): proto constants threaded into env so
      [ValidationMachine.apply_step] can compute per-block reward via
      [per_block_baker_reward_for env.test_constants]. *)
  test_constants : Constants.Parametric.t;
}

(** Legacy accessors for single-staker code paths.  [env.stakers] is the
    canonical source of truth; these aliases dereference the head. *)
let staker_contract (env : env) : Contract.t = Stdlib.List.hd env.stakers

let staker_acct (env : env) : Account.t = Stdlib.List.hd env.stakers_acct

let nth_staker_contract (env : env) (i : int) : Contract.t =
  Stdlib.List.nth env.stakers i

let nth_staker_acct (env : env) (i : int) : Account.t =
  Stdlib.List.nth env.stakers_acct i

(** Per-baker accessors (Phase 6.1).  [b = 0]: primary baker; [b = 1]:
    second_baker; [b = 2]: third_baker. *)
let nth_baker_contract (env : env) (b : int) : Contract.t =
  Stdlib.List.nth env.bakers b

let nth_baker_pkh (env : env) (b : int) : Signature.Public_key_hash.t =
  Stdlib.List.nth env.baker_pkhs b

(** Initial setup specification. Amounts in mutez. *)
type specs = {baker_self_stake : int; staker_amount : int}

(* =========================================================================
   Step type
   ========================================================================= *)

(** Scenario step.  All tez amounts in mutez.
    ExternalUnstake tau_tez: SymbolicMachine converts tez → pseudotokens via
    shares_of_tez; ConcreteMachine passes tez directly to the unstake
    entrypoint.  The resulting stk_staked_frozen change matches because both
    sides use the same floor-division formula. *)
type step =
  | SelfStake of int  (** baker self-stakes delta mutez *)
  | ExternalStake of int * int  (** staker idx externally stakes delta mutez *)
  | SelfUnstake of int  (** baker self-unstakes tau mutez *)
  | ExternalUnstake of int * int  (** staker idx unstakes tau_tez mutez *)
  | TickCycle  (** advance one full cycle (rho=0) *)
  | Finalize  (** finalize all matured unstake entries *)
  | Denounce of int  (** double-baking denunciation for cycle m *)
  | DenounceCurrent
      (** double-baking at [sigma.stk_cycle] — C-series bakeoff use *)
  | DenounceAttestation of int * int
      (** [DenounceAttestation (m, n)] — double-attestation denunciation
          for misbehaviour cycle [m] with attester slot count [n].
          The [n] value should match proto's
          [total_rights_denounced] for baker_0 at the misbehaviour
          level — ValidationMachine queries proto via
          [Context.get_attesting_power_for_delegate] to verify, and
          the test fails if they diverge.  Closes UNCOVERED §S17
          (Tier-5 P3, session 58, 2026-05-06).  Counterpart of
          [Denounce] for the [Double_attestation n] misbehaviour
          branch of [do_slash_pct]. *)
  | ChangeDelegate of int  (** staker idx exits the baker's state (T7) *)
  | SetDelegate of int * int
      (** [SetDelegate (staker_idx, baker_idx)]
                                        — staker registers as delegator of
                                        [baker_idx]'s state (T8 in spec sense).
                                        Phase 6.1 (session 33c): widened to
                                        accept a baker target index so the
                                        staker can re-delegate to a *different*
                                        baker (e.g. baker 2 after exiting
                                        baker 0 via ChangeDelegate).  [b = 0]
                                        preserves all pre-Phase-6.1 behaviour. *)
  | Reactivate  (** re-register baker as active (T5b, Finding 4f) *)

let pp_step fmt = function
  | SelfStake n -> Format.fprintf fmt "SelfStake(%d)" n
  | ExternalStake (i, n) -> Format.fprintf fmt "ExternalStake[%d](%d)" i n
  | SelfUnstake n -> Format.fprintf fmt "SelfUnstake(%d)" n
  | ExternalUnstake (i, n) -> Format.fprintf fmt "ExternalUnstake[%d](%d)" i n
  | TickCycle -> Format.pp_print_string fmt "TickCycle"
  | Finalize -> Format.pp_print_string fmt "Finalize"
  | Denounce m -> Format.fprintf fmt "Denounce(%d)" m
  | DenounceCurrent -> Format.pp_print_string fmt "DenounceCurrent"
  | DenounceAttestation (m, n) ->
      Format.fprintf fmt "DenounceAttestation(m=%d,n=%d)" m n
  | ChangeDelegate i -> Format.fprintf fmt "ChangeDelegate[%d]" i
  | SetDelegate (i, b) -> Format.fprintf fmt "SetDelegate[%d->%d]" i b
  | Reactivate -> Format.pp_print_string fmt "Reactivate"

(** Number of blocks per cycle from test constants. *)
let blocks_per_cycle = Int32.to_int test_constants.blocks_per_cycle

(** Order two block headers with the smaller hash first, as required by
    the [double_baking_evidence] encoding in [Op.double_baking]. *)
let order_block_headers bh1 bh2 =
  let h1 = Block_header.hash bh1 and h2 = Block_header.hash bh2 in
  if Block_hash.compare h1 h2 < 0 then (bh1, bh2) else (bh2, bh1)

(* =========================================================================
   Symbolic Machine  (pure — identity monad)
   ========================================================================= *)

module SymbolicMachine = struct
  open StakingModel

  (** Phase 6.2 (session 33d): state lifted from single [staking_state]
      to multi-baker [network_state].  Per-baker semantics is preserved
      via [apply_step_baker] which operates on a single pool with an
      explicit target-baker parameter; the network-level [apply_step]
      dispatches each step to the right pool ([baker_0]'s by default;
      [SetDelegate (_, b)] targets baker [b]'s state).

      Existing callers keep step-list semantics; the visible change is
      the state type (network_state) replacing [staking_state]. *)
  type t = network_state

  (** [apply_step_baker env target_baker cycle sigma s]: pure-pool single-step
      semantics.  The [target_baker] address is threaded into [do_stake]
      / [do_request_unstake] / [do_set_delegate] so the per-baker function
      knows which delegate it serves.  Stage A+C (2026-04-30): [cycle] is
      passed explicitly (was [sigma.stk_cycle]); the network's current
      cycle is read from [n.current_cycle] in [apply_step] and threaded
      through here. *)
  let apply_step_baker (env : env) (target_baker : StakingModel.address)
      (cycle : Cycle.t) (sigma : staking_state) (s : step) : staking_state =
    let {
      d;
      r;
      rights_delay = _;
      tolerable_inactivity = _;
      sp;
      p_db = _;
      g = _;
      l = _;
      w = _;
      k;
      e = _;
      delegate_staking_cap = _;
      delegate_edge_billionths = _;
    } =
      env.params
    in
    match s with
    | SelfStake delta -> (
        match
          do_stake k target_baker target_baker (Mutez.of_int delta) sigma
        with
        | Some s' -> s'
        | None ->
            raise
              (Failure
                 (Format.asprintf
                    "SymbolicMachine: SelfStake %d failed (forbidden=%b \
                     self_stake=%a)"
                    delta
                    sigma.stk_forbidden
                    Mutez.pp
                    sigma.stk_self_stake)))
    | ExternalStake (i, delta) -> (
        let a = nth_staker_addr i in
        match do_stake k target_baker a (Mutez.of_int delta) sigma with
        | Some s' -> s'
        | None ->
            raise
              (Failure
                 (Format.asprintf
                    "SymbolicMachine: ExternalStake[%d] %d failed"
                    i
                    delta)))
    | SelfUnstake tau ->
        (* F-05 closure (gate fix-before-step-2, 2026-05-08): mirror
           proto's [Unstake_requests_storage.finalize_and_add] atomic
           prepend-with-implicit-finalize semantics — at each
           request_unstake, first finalize any of the caller's matured
           queue entries, then add the new request.  Without this, spec
           and proto diverge whenever a staker chains unstakes across
           the unstake-window with an intervening slash: proto's atomic
           finalize captures pre-slash matured entries at full mutez at
           the SECOND unstake, while spec's later explicit Finalize
           step re-applies the slash to the still-queued entry. *)
        let sigma_finalized =
          let mature =
            List.filter
              (fun req ->
                List.equal Int.equal req.ureq_staker target_baker
                && Cycle.(cycle >= Cycle.add_int req.ureq_cycle (d + r)))
              sigma.stk_queue
          in
          List.fold_left
            (fun acc req ->
              match
                do_finalize d r sp req.ureq_staker req.ureq_cycle cycle acc
              with
              | Some s' -> s'
              | None -> acc)
            sigma
            mature
        in
        (match
           do_request_unstake
             target_baker
             target_baker
             (Mutez.of_int tau)
             cycle
             sigma_finalized
         with
        | Some s' -> s'
        | None ->
            raise
              (Failure
                 (Format.asprintf
                    "SymbolicMachine: SelfUnstake %d failed (self_stake=%a)"
                    tau
                    Mutez.pp
                    sigma_finalized.stk_self_stake)))
    | ExternalUnstake (i, tau_tez) ->
        (* F-05 closure (gate fix-before-step-2, 2026-05-08): same
           atomic-finalize-before-add semantics as SelfUnstake above. *)
        let a = nth_staker_addr i in
        let sigma_finalized =
          let mature =
            List.filter
              (fun req ->
                List.equal Int.equal req.ureq_staker a
                && Cycle.(cycle >= Cycle.add_int req.ureq_cycle (d + r)))
              sigma.stk_queue
          in
          List.fold_left
            (fun acc req ->
              match
                do_finalize d r sp req.ureq_staker req.ureq_cycle cycle acc
              with
              | Some s' -> s'
              | None -> acc)
            sigma
            mature
        in
        (match
           do_request_unstake
             target_baker
             a
             (Mutez.of_int tau_tez)
             cycle
             sigma_finalized
         with
        | Some s' -> s'
        | None ->
            raise
              (Failure
                 (Format.asprintf
                    "SymbolicMachine: ExternalUnstake[%d] tau_tez=%d failed \
                     (sf=%a ts=%a)"
                    i
                    tau_tez
                    Mutez.pp
                    sigma_finalized.stk_staked_frozen
                    Shares.pp
                    sigma_finalized.stk_total_shares)))
    | TickCycle ->
        (* Stage A+C (2026-04-30): per-baker TickCycle is unreachable —
           the network-level [apply_step] dispatches [TickCycle] to
           [do_global_tick] (cycle bump + tick all bakers at once).  This
           branch should never fire. *)
        raise
          (Failure
             "SymbolicMachine.apply_step_baker: TickCycle is handled at network \
              level via do_global_tick; per-baker dispatch is a bug")
    | Finalize ->
        let mature =
          List.filter
            (fun req -> Cycle.(cycle >= Cycle.add_int req.ureq_cycle (d + r)))
            sigma.stk_queue
        in
        List.fold_left
          (fun acc req ->
            match
              do_finalize d r sp req.ureq_staker req.ureq_cycle cycle acc
            with
            | Some s' -> s'
            | None -> acc)
          sigma
          mature
    | Denounce m -> (
        let {r; sp; p_db; _} = env.params in
        (* F-12 closure (2026-05-08): SymbolicMachine's [Denounce] step
           is a non-self denunciation (rewarded ≠ misbehaving baker by
           default — the harness's ValidationMachine routes [rewarded =
           second_baker] in [Op.double_baking]).  Pass [~is_self:false]
           to deduct the full slash from frozen, matching pre-F-12
           behavior verbatim. *)
        (* F-10 closure (gate fix-before-step-2, 2026-05-08): synthesize a
           unique (level, round) per denunciation cycle; level=m, round=0.
           Different cycles give different (level, round) tuples, avoiding
           spurious dedup in scenarios that issue one denunciation per cycle. *)
        match
          do_denounce
            r sp p_db 0 (Cycle.of_int m) ~level:m ~round:0 Double_baking
            ~is_self:false cycle sigma
        with
        | Some s' -> s'
        | None ->
            raise
              (Failure
                 (Format.asprintf
                    "SymbolicMachine: Denounce m=%d failed (cycle=%a r=%d)"
                    m
                    Cycle.pp
                    cycle
                    r)))
    | DenounceCurrent -> (
        let {r; sp; p_db; _} = env.params in
        let m = cycle in
        (* F-12 closure (2026-05-08): same non-self default as [Denounce].
           F-10 closure: level = Cycle.to_int m, round = 0. *)
        match
          do_denounce
            r sp p_db 0 m ~level:(Cycle.to_int m) ~round:0 Double_baking
            ~is_self:false cycle sigma
        with
        | Some s' -> s'
        | None ->
            raise
              (Failure
                 (Format.asprintf
                    "SymbolicMachine: DenounceCurrent failed (cycle=%a r=%d \
                     forbid=%b deact=%b)"
                    Cycle.pp
                    cycle
                    r
                    sigma.stk_forbidden
                    sigma.stk_deactivated)))
    | DenounceAttestation (m, n) -> (
        (* S17 closure (session 58, 2026-05-06): symbolic side of the
           Double_attestation slash branch.  [n] is the attester slot
           count specified by the test author; ValidationMachine
           verifies it matches proto's [total_rights_denounced] before
           applying.  See [do_slash_pct] [Double_attestation n] in
           [ConsensusStakingSpec.v].

           Note on section-variable plumbing: the OCaml [do_denounce]
           takes the spec's section variable [N] (= committee_size,
           used in [T_thrs := N / 3]) as the 4th argument.  This is
           DISTINCT from the attester slot count [n] which lives in
           the misbehaviour ADT [Double_attestation n].  For
           [Double_baking], the existing call passes 0 since the
           [Double_baking] slash formula doesn't reference [N].  For
           [Double_attestation], we must pass
           [csts.consensus_committee_size] so [T_thrs] matches proto's
           [threshold_max] (= committee_size × 1/3 with default
           [max_slashing_threshold]). *)
        let {r; sp; p_db; _} = env.params in
        let big_n = env.test_constants.consensus_committee_size in
        (* F-12 closure (2026-05-08): non-self default; ValidationMachine's
           [Op.double_attestation] sets [rewarded] to whichever baker
           proposes the denouncing block (not baker_0 the misbehaver). *)
        (* F-10 closure: level = m, round = 0. *)
        match
          do_denounce
            r
            sp
            p_db
            big_n
            (Cycle.of_int m)
            ~level:m
            ~round:0
            (Double_attestation n)
            ~is_self:false
            cycle
            sigma
        with
        | Some s' -> s'
        | None ->
            raise
              (Failure
                 (Format.asprintf
                    "SymbolicMachine: DenounceAttestation m=%d n=%d failed \
                     (cycle=%a r=%d)"
                    m
                    n
                    Cycle.pp
                    cycle
                    r)))
    | ChangeDelegate i -> (
        let a = nth_staker_addr i in
        match do_change_delegate a cycle sigma with
        | Some s' -> s'
        | None ->
            raise
              (Failure
                 (Format.asprintf
                    "SymbolicMachine: ChangeDelegate[%d] failed"
                    i)))
    | SetDelegate (i, _) -> (
        (* Per-baker [do_set_delegate]: register staker as delegator of
           [target_baker].  Network-level [apply_step] picks
           [target_baker] from the step's baker_idx. *)
        let a = nth_staker_addr i in
        match do_set_delegate target_baker a sigma with
        | Some s' -> s'
        | None ->
            raise
              (Failure
                 (Format.asprintf "SymbolicMachine: SetDelegate[%d] failed" i)))
    | Reactivate -> (
        match do_reactivate cycle sigma with
        | Some s' -> s'
        | None -> raise (Failure "SymbolicMachine: Reactivate failed"))

  (** Network-level dispatcher.  Each step picks its target baker:
      [SetDelegate (_, b)] targets baker [b]'s state; all other steps
      target [baker_0]'s state (legacy single-baker semantics).  The
      per-baker result is written back via [net_update].

      Phase 2v3 (2026-04-29): [TickCycle] is special-cased to fan out
      across **all** bakers in the network rather than only [baker_0].
      Mirrors proto's network-wide cycle-end pass that updates every
      active delegate's [Stake_repr.t] in storage at once.

      Stage A+C (2026-04-30): the fan-out is now a single call to
      [StakingModel.do_global_tick rho n], which bumps
      [n.current_cycle] and runs [tick_baker_cycle_end (current_cycle n)
      rho] on every baker.  Cycle is read from [n.current_cycle] for all
      other steps and passed into [apply_step_baker]. *)
  let apply_step (env : env) (n : t) (s : step) : t =
    match s with
    | TickCycle -> (
        let {
          d = _;
          r = _;
          rights_delay;
          tolerable_inactivity;
          sp = _;
          p_db = _;
          g;
          l;
          w;
          k;
          e;
          delegate_staking_cap = _;
          delegate_edge_billionths = _;
        } =
          env.params
        in
        (* Finding 7j alignment (session 50, 2026-05-05): the spec's
           [tick_all_bakers_with_sel] now writes at
           [cycle + 1 + consensus_rights_delay], directly mirroring
           proto's [new_cycle + consensus_rights_delay] convention
           (cycle here has [last_cycle] semantics).  The harness
           therefore passes raw [consensus_rights_delay] — pre-7j it
           passed [crd + 1] to compensate for the spec writing at
           [cycle + crd].
           Finding 7j enrichment: [l] threaded for snap_value's
           over-delegation cap [F * L]. *)
        let consensus_rights_delay =
          env.test_constants.consensus_rights_delay
        in
        match
          StakingModel.do_global_tick
            rights_delay
            tolerable_inactivity
            g
            l
            w
            k
            e
            consensus_rights_delay
            Mutez.zero
            n
        with
        | Some n' -> n'
        | None -> raise (Failure "SymbolicMachine: do_global_tick failed"))
    | _ ->
        let target_addr =
          match s with
          | SetDelegate (_, b) -> nth_baker_addr b
          | _ -> baker_addr
        in
        let cycle = n.StakingModel.current_cycle in
        let pool = net_lookup target_addr n in
        let pool' = apply_step_baker env target_addr cycle pool s in
        net_update target_addr pool' n

  let run env steps n = List.fold_left (apply_step env) n steps

  (** Return matured queue entries at the given [cycle].  Stage A+C
      (2026-04-30): [cycle] threaded explicitly (was [sigma.stk_cycle]). *)
  let matured_entries env (cycle : Cycle.t) (sigma : StakingModel.staking_state)
      =
    let {d; r; _} = env.params in
    List.filter
      (fun req -> Cycle.(cycle >= Cycle.add_int req.ureq_cycle (d + r)))
      sigma.stk_queue

  (** True iff there are any matured entries in the queue at [cycle]. *)
  let has_matured env (cycle : Cycle.t) (sigma : StakingModel.staking_state) =
    matured_entries env cycle sigma <> []
end

(* Finding 7c (2026-05-05): proto rejects attestations from forbidden
   delegates (validate_errors.ml's [Forbidden_delegate]).  After a
   [Denounce] step adds a delegate to proto's forbidden set, subsequent
   blocks must NOT include attestations from that delegate.  Filter
   [Context.get_attesters]'s output by [Context.Delegate.is_forbidden]
   on the attester's consensus_pkh (= delegate pkh in the test scenarios
   where no consensus-key rotation occurs).  Without this, the Phase 6.4
   reproducer fails immediately after [Denounce 9] with "delegate has
   committed too many misbehaviours" — the harness was injecting
   baker_0's attestation while baker_0 was forbidden. *)

(** Path M (2026-05-01): bake a single block with attestations for the
    parent block included as operations.  Required when
    [consensus_threshold_size > 0] so the new block reaches the attesting
    quorum and proto credits "Participated" to each attesting delegate
    via [record_attesting_participation].  Without attestations on every
    block, all delegates accumulate "Didn't_participate" entries in
    [Storage.Contract.Missed_attestations], and at cycle_end every
    delegate fails [check_and_reset_delegate_participation] →
    [gets_consensus_rewards = false] → all attesting rewards routed to
    [Lost_attesting_rewards] instead of being distributed.  Mirrors the
    pattern used in [test_seed.ml::bake_and_attest_block].

    Phase 7 follow-up (session 42, 2026-05-04): the [_meta] sibling
    returns [(Block.t * Block.full_metadata)] via
    [Block.bake_with_metadata] for scenario paths that need to gate
    cycle-end injections on proto's [Lost_*_rewards] events.  The
    plain variant calls the [_meta] one and discards the metadata. *)
let filter_non_forbidden_attesting_slots (blk : Block.t)
    (slots : Op.attesting_slot list) : Op.attesting_slot list tzresult Lwt.t =
  let open Lwt_result_syntax in
  List.filter_es
    (fun (s : Op.attesting_slot) ->
      let* forbidden = Context.Delegate.is_forbidden (B blk) s.consensus_pkh in
      return (not forbidden))
    slots

let bake_one_with_attestations_meta
    ?(operation : Operation.packed option = None) (policy : Block.baker_policy)
    (blk : Block.t) : (Block.t * Block.full_metadata) tzresult Lwt.t =
  let open Lwt_result_syntax in
  let level = Block.current_level blk in
  if Int32.compare level 1l < 0 then
    match operation with
    | Some op -> Block.bake_with_metadata ~policy ~operation:op blk
    | None -> Block.bake_with_metadata ~policy blk
  else
    let* attesters = Context.get_attesters (B blk) in
    let attesting_slots =
      Stdlib.List.map Op.attesting_slot_of_attester attesters
    in
    let* attesting_slots =
      filter_non_forbidden_attesting_slots blk attesting_slots
    in
    let* attestations =
      List.map_es
        (fun attesting_slot -> Op.attestation ~attesting_slot blk)
        attesting_slots
    in
    let operations =
      match operation with
      | Some op -> attestations @ [op]
      | None -> attestations
    in
    Block.bake_with_metadata ~policy ~operations blk

let bake_one_with_attestations ?(operation : Operation.packed option = None)
    (policy : Block.baker_policy) (blk : Block.t) : Block.t tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* blk', _meta = bake_one_with_attestations_meta ~operation policy blk in
  return blk'

(* =========================================================================
   Concrete Machine  (tzresult Lwt.t monad)
   ========================================================================= *)

module ConcreteMachine = struct
  open Lwt_result_syntax

  type t = Block.t

  let tez n = Tez.of_mutez_exn (Int64.of_int n)

  (** [apply_step env bake_policy blk s] applies step [s] to block [blk].
      [bake_policy] controls which baker proposes the resulting block.
      Use [By_round 0] when baker is not forbidden (let the protocol select
      the proposer), and [By_account second_baker_pkh] after Denounce. *)
  let apply_step (env : env) (bake_policy : Block.baker_policy) (blk : t)
      (s : step) : t tzresult Lwt.t =
    (* Pre-create an incremental context so that Op.* calls receive (I inc).
       The inc is only needed for operation nonces; the actual proposer is
       determined by bake_policy at Block.bake time. *)
    let* inc = Incremental.begin_construction ~policy:bake_policy blk in
    (* Path M (2026-05-01): when [consensus_threshold_size > 0], every block
       must include attestations from a quorum of delegates or [Block.bake]
       fails.  Wrap the bake call to inject parent-block attestations
       alongside the step-specific operation(s). *)
    let need_att = env.test_constants.consensus_threshold_size > 0 in
    let bake_step_one ?operation blk =
      if need_att then bake_one_with_attestations ~operation bake_policy blk
      else
        match operation with
        | Some op -> Block.bake ~policy:bake_policy ~operation:op blk
        | None -> Block.bake ~policy:bake_policy blk
    in
    let bake_step_many ~operations blk =
      if need_att then
        let* slots = Context.get_attesters (B blk) in
        let* attestations =
          List.map_es
            (fun attester ->
              let attesting_slot = Op.attesting_slot_of_attester attester in
              Op.attestation ~attesting_slot blk)
            slots
        in
        Block.bake
          ~policy:bake_policy
          ~operations:(attestations @ operations)
          blk
      else Block.bake ~policy:bake_policy ~operations blk
    in
    match s with
    | SelfStake delta ->
        let* op =
          Op.transaction
            (I inc)
            ~entrypoint:Entrypoint.stake
            ~fee:Tez.zero
            env.baker
            env.baker
            (tez delta)
        in
        bake_step_one ~operation:op blk
    | ExternalStake (i, delta) ->
        let c = nth_staker_contract env i in
        let* op =
          Op.transaction
            (I inc)
            ~entrypoint:Entrypoint.stake
            ~fee:Tez.zero
            c
            c
            (tez delta)
        in
        bake_step_one ~operation:op blk
    | SelfUnstake tau ->
        let* op =
          Op.transaction
            (I inc)
            ~entrypoint:Entrypoint.unstake
            ~fee:Tez.zero
            env.baker
            env.baker
            (tez tau)
        in
        bake_step_one ~operation:op blk
    | ExternalUnstake (i, tau_tez) ->
        let c = nth_staker_contract env i in
        let* op =
          Op.transaction
            (I inc)
            ~entrypoint:Entrypoint.unstake
            ~fee:Tez.zero
            c
            c
            (tez tau_tez)
        in
        bake_step_one ~operation:op blk
    | TickCycle -> Block.bake_until_n_cycle_end ~policy:bake_policy 1 blk
    | Finalize ->
        (* Build ops for all participants that could have matured entries.
           The protocol no-ops finalize_unstake if there is nothing to
           finalize, so it is safe to always include all ops.  A.3 Session 3:
           iterates over every external staker in [env.stakers]. *)
        let* op_baker =
          Op.transaction
            (I inc)
            ~entrypoint:Entrypoint.finalize_unstake
            ~fee:Tez.zero
            env.baker
            env.baker
            Tez.zero
        in
        let* op_stakers =
          List.map_es
            (fun c ->
              Op.transaction
                (I inc)
                ~entrypoint:Entrypoint.finalize_unstake
                ~fee:Tez.zero
                c
                c
                Tez.zero)
            env.stakers
        in
        bake_step_many ~operations:(op_baker :: op_stakers) blk
    | Denounce _ | DenounceCurrent | DenounceAttestation _ ->
        (* Handled directly in ValidationMachine.apply_step; never reaches here. *)
        assert false
    | ChangeDelegate i ->
        (* A.2 graduation (2026-04-22).  Proto op: [Op.delegation staker
           None] removes the staker's delegation to baker.  Proto
           automatically unstakes the staker's frozen share of the
           delegate's state into the staker's unstake_deposits queue —
           mirroring the spec's [do_change_delegate], which sets
           [ledger[staker] := 0] and queues a full-unstake request.
           Verified by
           [test/regressions/test_staking_a2_change_delegate_conformance.ml].

           Post-ChangeDelegate semantics (Finding 6 + A.3 multi-staker,
           2026-04-22).  After [Op.delegation staker None], any subsequent
           [Op.stake] from the same staker errors in proto ("cannot stake:
           account is not delegated").  Spec mirrors this rejection per-
           address: [staking_state] has field
           [stk_delegated_set : address list], and [do_stake]'s external
           case returns [None] when [caller ∉ stk_delegated_set].
           [genopt_external_stake] self-gates on [staker_addr ∈ set].
           Verified by
           [test/regressions/test_staking_a2_post_changedelegate_externalstake.ml]. *)
        let c = nth_staker_contract env i in
        let* op = Op.delegation ~force_reveal:false (B blk) c None in
        bake_step_one ~operation:op blk
    | SetDelegate (i, b) ->
        (* T8 (A.3 Session 2, 2026-04-23; Phase 6.1 widened 2026-04-25).
           Proto op: [Op.delegation staker (Some baker_b_pkh)] migrates
           [staker_i] under baker [b]'s delegation.  Idempotent when [b]
           is the staker's current delegate. *)
        let c = nth_staker_contract env i in
        let target_pkh = nth_baker_pkh env b in
        let* op =
          Op.delegation ~force_reveal:false (B blk) c (Some target_pkh)
        in
        bake_step_one ~operation:op blk
    | Reactivate ->
        (* Proto: baker reactivates via self-delegation (register_as_delegate).
           We bake a block carrying a re-delegation Op.delegation from baker
           to itself.  Under [test_constants.consensus_threshold_size = 0]
           this block is valid even if baker is currently deactivated (no
           attestation quorum required), and it clears the inactivity flag. *)
        let* op =
          Op.delegation
            ~force_reveal:false
            (B blk)
            env.baker
            (Some env.baker_pkh)
        in
        bake_step_one ~operation:op blk

  let run env steps blk =
    List.fold_left_es
      (fun b s -> apply_step env (Block.By_round 0) b s)
      blk
      steps
end

(* =========================================================================
   Projection: Block.t → (own_frozen, staked_frozen, total_shares)
   ========================================================================= *)

(** Project a baker's staking state from a baked block.
    Returns (stk_self_stake, stk_staked_frozen, stk_total_shares) as
    phantom-typed values — compile-time guarantee that the caller does
    not swap mutez for shares or vice versa.

    Phase 6.3 (session 33e): now takes a baker target index [b].
    [b = 0] preserves the legacy behaviour (queries [env.baker]
    / [env.baker_pkh]); [b > 0] queries the corresponding entry of
    [env.bakers] / [env.baker_pkhs]. *)
let project_baker (blk : Block.t) (env : env) (b : int) :
    (StakingModel.Mutez.t * StakingModel.Mutez.t * StakingModel.Shares.t)
    tzresult
    Lwt.t =
  let open Lwt_result_syntax in
  let baker_contract = nth_baker_contract env b in
  let baker_pkh = nth_baker_pkh env b in
  let* own_opt = Context.Contract.staked_balance (B blk) baker_contract in
  let own_frozen = Option.value own_opt ~default:Tez.zero in
  let* total_frozen =
    Context.Delegate.current_frozen_deposits (B blk) baker_pkh
  in
  let staked_frozen =
    Option.value (Tez.sub_opt total_frozen own_frozen) ~default:Tez.zero
  in
  let* total_shares = Context.Delegate.staking_denominator (B blk) baker_pkh in
  return
    ( StakingModel.Mutez.of_int (Tez.to_mutez own_frozen |> Int64.to_int),
      StakingModel.Mutez.of_int (Tez.to_mutez staked_frozen |> Int64.to_int),
      StakingModel.Shares.of_int (Z.to_int total_shares) )

(** Legacy single-baker [project] — backward-compatible wrapper that
    queries baker_0.  Existing code paths unchanged.  New per-baker
    callers should use [project_baker]. *)
let project (blk : Block.t) (env : env) :
    (StakingModel.Mutez.t * StakingModel.Mutez.t * StakingModel.Shares.t)
    tzresult
    Lwt.t =
  project_baker blk env 0

(** Per-staker pseudotoken balance projection (A.3 Session 3 close-out,
    2026-04-23).  Returns [(staker_addrs.(i), balance_i)] pairs where
    [balance_i] is proto's live per-delegator pseudotoken count via
    [Context.Contract.staking_numerator].

    Without this, aggregate [stk_total_shares] could stay in lockstep
    while a per-staker divergence balanced out across stakers (e.g.
    model credits staker 0 with 100 shares that proto credited to
    staker 1, aggregate 100+N both sides).  Checking the per-staker
    split closes that class. *)
let project_ledger (blk : Block.t) (env : env) :
    (StakingModel.address * StakingModel.Shares.t) list tzresult Lwt.t =
  let open Lwt_result_syntax in
  List.map_es
    (fun (addr, contract) ->
      let* z = Context.Contract.staking_numerator (B blk) contract in
      return (addr, StakingModel.Shares.of_int (Z.to_int z)))
    (Stdlib.List.combine staker_addrs env.stakers)

(* =========================================================================
   Validation Machine  (lockstep: concrete + symbolic with projection check)
   ========================================================================= *)

(** Phase 6.6.2.b helpers — query block proposer and inject reward. *)

(** Returns the index in [env.baker_pkhs] of the baker that proposed
    [blk], if any.  Uses proto's [Block.block_producer], which returns
    the consensus key (whose [.delegate] field is the baker's pkh). *)
let find_block_proposer_idx (env : env) (blk : Block.t) :
    int option tzresult Lwt.t =
  let open Lwt_result_syntax in
  let* ck = Block.block_producer blk in
  let proposer_pkh = ck.Consensus_key.delegate in
  let rec find_idx i = function
    | [] -> None
    | pkh :: rest ->
        if Signature.Public_key_hash.equal pkh proposer_pkh then Some i
        else find_idx (i + 1) rest
  in
  return (find_idx 0 env.baker_pkhs)

(** Phase 7 / Finding 7b residual diagnostic (session 41, 2026-05-04).
    Hypothesis 1: per-block proposer-reward count discrepancy.  When
    [STAKING_REWARD_DEBUG=1] is set, prints proto-side balance updates
    for the freshly-baked block — one line per [Deposits[Baker pkh]]
    Credited event (filtered to bakers in [env.baker_pkhs]) plus one
    line per [Baking_rewards]/[Baking_bonuses]/[Attesting_rewards]/
    [Dal_attesting_rewards] Debited event.  Interleaves with the
    existing [reward 6.6.5+ split] log from [inject_block_reward], so
    we can do a side-by-side count of how many per-block proposer-
    reward events the harness fires vs proto.

    The earlier closure of Path-K identified that the proto-side
    proposer-key indexing under attestation injection is non-trivial;
    if the harness's [find_block_proposer_idx] silently returns [None]
    for some blocks, [inject_block_reward] short-circuits while proto
    still pays out — that's a candidate cause of the residual +71,348
    mutez. *)
let debug_reward () =
  match Sys.getenv_opt "STAKING_REWARD_DEBUG" with
  | Some ("1" | "true") -> true
  | _ -> false

let dump_proto_per_block_credits (env : env) (blk : Block.t)
    (meta : Block.full_metadata) =
  if debug_reward () then
    let cycle = Block.current_cycle blk in
    let level = Block.current_level blk in
    let updates = Block.get_balance_updates_from_metadata meta in
    let pkh_to_baker_idx pkh =
      let rec loop i = function
        | [] -> None
        | p :: rest ->
            if Signature.Public_key_hash.equal p pkh then Some i
            else loop (i + 1) rest
      in
      loop 0 env.baker_pkhs
    in
    List.iter
      (fun item ->
        match item with
        | Receipt.Balance_update_item
            (Receipt.Deposits (Receipt.Baker pkh), Receipt.Credited tez, _) -> (
            match pkh_to_baker_idx pkh with
            | Some i ->
                Format.eprintf
                  "[proto credit] cycle=%a level=%ld baker=%d Deposits[Baker] \
                   Credited %Ld@."
                  Cycle.pp
                  cycle
                  level
                  i
                  (Tez.to_mutez tez)
            | None -> ())
        | Receipt.Balance_update_item
            (Receipt.Deposits (Receipt.Baker_edge pkh), Receipt.Credited tez, _)
          -> (
            match pkh_to_baker_idx pkh with
            | Some i ->
                Format.eprintf
                  "[proto credit] cycle=%a level=%ld baker=%d \
                   Deposits[Baker_edge] Credited %Ld@."
                  Cycle.pp
                  cycle
                  level
                  i
                  (Tez.to_mutez tez)
            | None -> ())
        | Receipt.Balance_update_item
            (Receipt.Baking_rewards, Receipt.Debited tez, _) ->
            Format.eprintf
              "[proto debit ] cycle=%a level=%ld Baking_rewards Debited %Ld@."
              Cycle.pp
              cycle
              level
              (Tez.to_mutez tez)
        | Receipt.Balance_update_item
            (Receipt.Baking_bonuses, Receipt.Debited tez, _) ->
            Format.eprintf
              "[proto debit ] cycle=%a level=%ld Baking_bonuses Debited %Ld@."
              Cycle.pp
              cycle
              level
              (Tez.to_mutez tez)
        | Receipt.Balance_update_item
            (Receipt.Attesting_rewards, Receipt.Debited tez, _) ->
            Format.eprintf
              "[proto debit ] cycle=%a level=%ld Attesting_rewards Debited \
               %Ld@."
              Cycle.pp
              cycle
              level
              (Tez.to_mutez tez)
        | Receipt.Balance_update_item
            (Receipt.Dal_attesting_rewards, Receipt.Debited tez, _) ->
            Format.eprintf
              "[proto debit ] cycle=%a level=%ld Dal_attesting_rewards Debited \
               %Ld@."
              Cycle.pp
              cycle
              level
              (Tez.to_mutez tez)
        | Receipt.Balance_update_item
            ( Receipt.Lost_attesting_rewards (pkh, suff_part, rev_nonces),
              Receipt.Credited tez,
              _ ) -> (
            match pkh_to_baker_idx pkh with
            | Some i ->
                Format.eprintf
                  "[proto LOST  ] cycle=%a level=%ld baker=%d \
                   Lost_attesting_rewards %Ld (suff_part=%b nonces=%b)@."
                  Cycle.pp
                  cycle
                  level
                  i
                  (Tez.to_mutez tez)
                  suff_part
                  rev_nonces
            | None -> ())
        | Receipt.Balance_update_item
            (Receipt.Lost_dal_attesting_rewards pkh, Receipt.Credited tez, _)
          -> (
            match pkh_to_baker_idx pkh with
            | Some i ->
                Format.eprintf
                  "[proto LOST  ] cycle=%a level=%ld baker=%d \
                   Lost_dal_attesting_rewards %Ld@."
                  Cycle.pp
                  cycle
                  level
                  i
                  (Tez.to_mutez tez)
            | None -> ())
        | _ -> ())
      updates

(* Finding 7d closure (session 43, 2026-05-04): the
   [override_snap_at_cycle_from_proto] proto-as-oracle helper introduced
   in session 42 (β override) is REMOVED.  Its purpose was to mask the
   spec's old [snap_value sigma = (stk_self+stk_staked, stk_delegated)]
   reading current [stk_delegated] when proto's stored snap actually
   tracks [Full_staking_balance_repr.min_delegated_in_cycle].  The spec
   now carries [stk_min_delegated_in_cycle] (cycle-end reset in
   [tick_baker_cycle_end]; min-update in [do_stake]'s [delta / W]
   decrement to [stk_delegated]) and [snap_value]'s wdel reads the min,
   so no proto-side oracle is needed at the snap-write boundary. *)

(** Option B (2026-05-04): query proto's RAW [current_delegated] (matching
    [Full_staking_balance_repr.current_delegated]) and
    [min_delegated_in_current_cycle] for a baker.  Used to seed the
    model's [stk_delegated] (raw) and [stk_min_delegated_in_cycle]
    (raw) at [build()] time.

    Note: [Context.Delegate.info.delegated_balance] does NOT match
    proto's [current_delegated] — it returns
    [staking_balance - full_balance] (= delegators' non-self-delegate
    portion only).  Proto's [current_delegated] includes the baker's
    OWN contract spendable (since the baker self-delegates to itself).
    Compute it as [staking_balance - frozen_deposits]. *)
let query_baker_raw_delegated (env : env) (blk : Block.t) (b : int) :
    (StakingModel.Mutez.t * StakingModel.Mutez.t) tzresult Lwt.t =
  let open Lwt_result_syntax in
  let baker_pkh = nth_baker_pkh env b in
  let* info = Context.Delegate.info (B blk) baker_pkh in
  let* staking_balance = Context.Delegate.staking_balance (B blk) baker_pkh in
  let* frozen_deposits =
    Context.Delegate.current_frozen_deposits (B blk) baker_pkh
  in
  let raw_tez =
    match Tez.( -? ) staking_balance frozen_deposits with
    | Ok t -> t
    | Error _ -> Tez.zero
  in
  let raw = StakingModel.Mutez.of_int (Tez.to_mutez raw_tez |> Int64.to_int) in
  let raw_min =
    let min_tez, _ = info.min_delegated_in_current_cycle in
    StakingModel.Mutez.of_int (Tez.to_mutez min_tez |> Int64.to_int)
  in
  return (raw, raw_min)

(** Finding 7k (session 52, 2026-05-05) — harness compensation for the
    spec's [do_set_delegate] / [do_change_delegate] not tracking
    delegator balances.

    Proto's [Contract_delegate_storage.set_delegate] calls
    [Stake_storage.add_delegated_stake new_delegate caller_balance] (and
    symmetric remove for the old delegate, if any), so the new
    delegate's RAW [Full_staking_balance_repr.delegated] field grows by
    the caller's full current spendable balance at op-application time.
    The spec's [do_set_delegate] is a registration-only step
    (`stk_delegated_set` extension); it does NOT track delegator
    balances by design — the spec's abstraction boundary excludes
    individual delegator tez.  See [STATUS.md §"Trust root" Finding 7k]
    for the gap, and [theories/ConsensusStakingSpec.v::do_set_delegate]
    for the truthful docstring.

    [bump_delegated_for_set_delegate baker_idx caller_balance n] adds
    [caller_balance] to baker_idx's state's [stk_delegated] —
    semantically mirrors proto's [add_delegated_stake new_delegate
    caller_balance] without importing balance tracking into the spec.
    The caller is responsible for querying [Context.Contract.balance
    caller] (Lwt-side) BEFORE invoking this helper, since it lives
    inside synchronous [model_op] callbacks of [bake_with_model].

    Symmetric helper for [do_change_delegate] would debit
    [caller_balance] from the old delegate and credit the new — not
    yet provided since current scenarios don't exercise non-zero
    caller_balance change_delegate; add when needed.

    [Remove when:] delegation specification composes with the token
    CMBT (per [feedback_staking_delegation_architecture.md]) and the
    composed model tracks delegator balances internally. *)
let bump_delegated_for_set_delegate (baker_idx : int)
    (caller_balance : StakingModel.Mutez.t) (n : StakingModel.network_state) :
    StakingModel.network_state =
  let baker_a = nth_baker_addr baker_idx in
  let pool = StakingModel.net_lookup baker_a n in
  let new_deleg = StakingModel.Mutez.(pool.stk_delegated + caller_balance) in
  let pool' = {pool with StakingModel.stk_delegated = new_deleg} in
  StakingModel.net_update baker_a pool' n

(** Phase 6.6.5 / Phase 6.6.5+ — query proto's [Stake_repr.t] for the
    given baker's active cycle (= [new_cycle + consensus_rights_delay])
    and return its [(frozen, weighted_delegated)] in mutez.

    Originally introduced (session 33n, Phase 6.6.5) to compute
    [to_spendable] proto-side and pre-subtract it from [rho] before
    invoking [do_reward_net], because the model's [stk_delegated] was
    hard-zero for bootstrap bakers and its split therefore put the
    full reward into [stk_self_stake].

    After the [stk_delegated] lift (commit ec704f013c, Phase 6.6.5+),
    the model splits [to_spendable] internally; [query_baker_stake_split]
    is now used at [build()] time to seed the per-baker selection slots
    via [stake_for_cycle.weighted_delegated] (proto's stored snap value). *)
let query_baker_stake_split (env : env) (blk : Block.t) (b : int) :
    (StakingModel.Mutez.t * StakingModel.Mutez.t) tzresult Lwt.t =
  let open Lwt_result_syntax in
  let baker_pkh = nth_baker_pkh env b in
  let cycle = Block.current_cycle blk in
  (* Path D (2026-05-01): query at the CURRENT cycle (not active_cycle =
     current + consensus_rights_delay).  Proto's per-block reward path
     ([Shared_stake.pay_rewards] when called without [~active_stake] reads
     [stake_distribution_for_current_cycle]) and per-cycle attesting reward
     path ([distribute_attesting_rewards] for cycle K reads cycle K-1's
     stored distribution) both consume the snap STORED for the current
     cycle.  The earlier active_cycle query (Phase 6.6.5+, before Path D)
     mirrored proto's compute_reward_distrib's per-cycle helper-call
     pattern but over-estimated wdel by the small per-cycle delta —
     observed as the +856 mutez baker_2 over-credit on the Phase 6.4
     reproducer post-Path-D snap-cycle alignment. *)
  let* stake = Context.Delegate.stake_for_cycle (B blk) cycle baker_pkh in
  let frozen =
    StakingModel.Mutez.of_int (Tez.to_mutez stake.frozen |> Int64.to_int)
  in
  let wdel =
    StakingModel.Mutez.of_int
      (Tez.to_mutez stake.weighted_delegated |> Int64.to_int)
  in
  return (frozen, wdel)

(** Phase 6.4 reproducer trace helper (observation-only, gated by
    [STAKING_PHASE64_TRACE=1]).  Prints, for each baker in [env.baker_pkhs]:
      model: stk_self_stake, stk_staked_frozen, stk_delegated
      proto: own_frozen, staked_frozen, weighted_delegated (snap at current cycle)
    Used to capture per-cycle deltas in the bake_loop / cycle-end paths to
    diagnose the residual divergence on baker_0. *)
let dump_baker_trace (env : env) (blk : Block.t)
    (n : StakingModel.network_state) (label : string) : unit tzresult Lwt.t =
  let open Lwt_result_syntax in
  let trace_on =
    match Sys.getenv_opt "STAKING_PHASE64_TRACE" with
    | Some ("1" | "true") -> true
    | _ -> false
  in
  if not trace_on then return ()
  else
    let n_bakers = List.length env.baker_pkhs in
    let cycle = Block.current_cycle blk in
    List.iter_es
      (fun b ->
        let sigma = StakingModel.net_lookup (nth_baker_addr b) n in
        let* own_f, staked_f, _shares = project_baker blk env b in
        let* _frozen_snap, wdel_snap = query_baker_stake_split env blk b in
        let* raw_d, raw_min_d = query_baker_raw_delegated env blk b in
        let baker_contract = nth_baker_contract env b in
        let baker_pkh = nth_baker_pkh env b in
        let* spendable = Context.Contract.balance (B blk) baker_contract in
        let* full_bal = Context.Delegate.full_balance (B blk) baker_pkh in
        Format.eprintf
          "[trace %s] cycle=%a baker=%d | model self=%a staked=%a del=%a \
           min=%a snap_min=%a | proto own=%a staked=%a wdel=%a raw_del=%a \
           raw_min=%a spend=%Ld full=%Ld@."
          label
          Cycle.pp
          cycle
          b
          StakingModel.Mutez.pp
          sigma.StakingModel.stk_self_stake
          StakingModel.Mutez.pp
          sigma.StakingModel.stk_staked_frozen
          StakingModel.Mutez.pp
          sigma.StakingModel.stk_delegated
          StakingModel.Mutez.pp
          sigma.StakingModel.stk_min_delegated_in_cycle
          StakingModel.Mutez.pp
          sigma.StakingModel.stk_snap_min
          StakingModel.Mutez.pp
          own_f
          StakingModel.Mutez.pp
          staked_f
          StakingModel.Mutez.pp
          wdel_snap
          StakingModel.Mutez.pp
          raw_d
          StakingModel.Mutez.pp
          raw_min_d
          (Tez.to_mutez spendable)
          (Tez.to_mutez full_bal) ;
        return ())
      (Stdlib.List.init n_bakers (fun b -> b))

(** Apply spec-side per-block reward to the model's network state.
    Reads the proposer of [blk] via proto, computes [rho] via
    [per_block_baker_reward_for env.test_constants] (AI coefficient
    [1/1] — Phase 6.6.3 candidate), and applies [do_reward_net] to
    the proposer's state.

    Under [test_constants] (zero issuance) [rho = 0] so the call is a
    no-op.  Under [test_constants_with_issuance] [rho > 0] and the
    spec-side reward semantics fire — closing (or surfacing) the
    Phase 6.4/6.5 reward-drift gap. *)
let inject_block_reward ?(parent : Block.t option = None) (env : env)
    (n : StakingModel.network_state) (blk : Block.t) :
    StakingModel.network_state tzresult Lwt.t =
  let open Lwt_result_syntax in
  (* Phase 6.6.3.b: live AI coefficient from proto.  Falls back to 1/1
     if the query fails (e.g. unactivated AI).  Crucial for matching
     proto's actual per-block credit under [test_constants_with_issuance].
     Path K (2026-05-01): pass the parent block's ctxt so
     [For_RPC.get_reward_coeff] sees the cycle BEFORE the to-be-applied
     block — fixes the cycle-boundary fallback to Q.one. *)
  let* ai_num, ai_den = query_ai_coefficient ~parent env.test_constants blk in
  (* Phase 6.6.6 (2026-05-01): pass slots_attested + committee_size to
     [per_block_proposer_reward_for] so the bonus term is included.
     Phase 7 (session 41, 2026-05-04): the spec parameters now mirror
     proto's [Baking.bonus_baking_reward] (else branch) formula
     [bonus = (full / max_extra) × extra] where:
       max_extra = consensus_committee_size - consensus_threshold_size
       extra     = attesting_power - consensus_threshold_size
     Phase 7 Finding 7g (session 45, 2026-05-05): query proto for the
     ACTUAL [attesting_power] of the just-baked block instead of
     assuming [attesting_power = consensus_committee_size].  When a
     baker is forbidden post-Denounce, [filter_non_forbidden_attesting_
     slots] in [bake_setup] / [bake_one_with_attestations_meta] drops
     that baker's attestations, so the included attesting_power is
     strictly less than the committee size.  Sum
     [a.attesting_power] over [Context.get_attesters (B parent)]
     filtered by [Context.Delegate.is_forbidden] to mirror exactly
     what the bake helpers injected.  Closes the ~41K mutez baker_1
     drift after Denounce 9 on the Phase 6.4 reproducer. *)
  let max_extra =
    env.test_constants.consensus_committee_size
    - env.test_constants.consensus_threshold_size
  in
  let committee_size = max_extra in
  (* Phase 7 follow-up (session 42, 2026-05-04): level-1 attestation
     gate — proto's [bake_setup] uses [bake_plain] for the level-1
     block (no attestations injected because the parent is genesis
     with no validators); proto's [Apply.apply_manager_operations]
     then sees [attesting_power = 0] and credits no bonus on level 1.
     Verified empirically by the trace at level=1: [Baking_rewards]
     fires (245463+1554598) but no [Baking_bonuses] debit appears.
     Setting [slots_attested = 0] for level 1 mirrors this. *)
  let level_int = Int32.to_int (Block.current_level blk) in
  let* slots_attested =
    if env.test_constants.consensus_threshold_size > 0 && level_int > 1 then
      match parent with
      | Some parent_blk ->
          let* attesters = Context.get_attesters (B parent_blk) in
          let* non_forbidden =
            List.filter_es
              (fun (a : Context.attester) ->
                let* forbidden =
                  Context.Delegate.is_forbidden (B parent_blk) a.consensus_key
                in
                return (not forbidden))
              attesters
          in
          let attesting_power =
            List.fold_left
              (fun acc (a : Context.attester) ->
                acc + Int64.to_int a.attesting_power)
              0
              non_forbidden
          in
          let extra =
            attesting_power - env.test_constants.consensus_threshold_size
          in
          return (max 0 extra)
      | None ->
          (* No parent ctxt available — fall back to assuming a full
             quorum.  Only happens at level <=1 in current call sites,
             which is gated above. *)
          return max_extra
    else return 0
  in
  (* Phase 7 follow-up (session 42, 2026-05-04): split [rho] into
     [rho_fixed] (Baking_rewards pot) and [rho_bonus] (Baking_bonuses
     pot) and inject each through [do_reward_net] separately.  Proto
     emits two distinct [Token.transfer] calls per block — one per
     pot — each running [Shared_stake.share] independently with its
     own ceil/floor split.  Collapsing both into a single
     [do_reward_net] call rounds once where proto rounds twice; the
     per-block discrepancy is ≤ 1 mutez/pot, but accumulates across
     dozens of cycles × dozens of blocks/cycle × multiple bakers.
     Spec equivalence by construction: both per-pot facade entries
     delegate to the auto-extracted [Z_in.per_block_*_reward] in
     [theories/RewardFormula.v]. *)
  let rho_fixed =
    per_block_fixed_reward_for
      ~ai_coeff_num:ai_num
      ~ai_coeff_den:ai_den
      env.test_constants
  in
  let rho_bonus =
    per_block_bonus_reward_for
      ~ai_coeff_num:ai_num
      ~ai_coeff_den:ai_den
      ~slots_attested
      ~committee_size
      env.test_constants
  in
  let rho_total = StakingModel.Mutez.(rho_fixed + rho_bonus) in
  if
    match Sys.getenv_opt "STAKING_REWARD_DEBUG" with
    | Some ("1" | "true") -> true
    | _ -> false
  then
    Format.eprintf
      "[reward 6.6.5] cycle=%a ai=%d/%d rho_spec=%a (fixed=%a bonus=%a)@."
      Cycle.pp
      (Block.current_cycle blk)
      ai_num
      ai_den
      StakingModel.Mutez.pp
      rho_total
      StakingModel.Mutez.pp
      rho_fixed
      StakingModel.Mutez.pp
      rho_bonus ;
  if StakingModel.Mutez.(rho_total = zero) then return n
  else
    let* idx_opt = find_block_proposer_idx env blk in
    match idx_opt with
    | None ->
        (* Block was baked by a delegate not in env.baker_pkhs — should
           not happen in our 3-baker setup but skip rather than fail. *)
        return n
    | Some b ->
        let baker_addr_b = nth_baker_addr b in
        let {g; k; e; _} = env.params in
        let dbg =
          match Sys.getenv_opt "STAKING_REWARD_DEBUG" with
          | Some ("1" | "true") -> true
          | _ -> false
        in
        let inject_pot (label : string) (rho : StakingModel.Mutez.t)
            (n_acc : StakingModel.network_state) :
            StakingModel.network_state tzresult Lwt.t =
          if StakingModel.Mutez.(rho = zero) then return n_acc
          else
            let pool_before = StakingModel.net_lookup baker_addr_b n_acc in
            let self_before = pool_before.StakingModel.stk_self_stake in
            match StakingModel.do_reward_net g k e baker_addr_b rho n_acc with
            | Some n' ->
                (if dbg then
                   let pool_after = StakingModel.net_lookup baker_addr_b n' in
                   let self_after = pool_after.StakingModel.stk_self_stake in
                   Format.eprintf
                     "[model credit per-block %s] cycle=%a level=%ld baker=%d \
                      baker_inc(self_stake)=%a (rho=%a)@."
                     label
                     Cycle.pp
                     (Block.current_cycle blk)
                     (Block.current_level blk)
                     b
                     StakingModel.Mutez.pp
                     StakingModel.Mutez.(self_after - self_before)
                     StakingModel.Mutez.pp
                     rho) ;
                return n'
            | None ->
                QCheck2.Test.fail_reportf
                  "inject_block_reward: do_reward_net returned None for \
                   baker_%d pot=%s rho=%a"
                  b
                  label
                  StakingModel.Mutez.pp
                  rho
        in
        let* n = inject_pot "fixed" rho_fixed n in
        let* n = inject_pot "bonus" rho_bonus n in
        return n

(** Phase 7 / Finding 7b residual sub-axis closure (session 41, 2026-05-04).
    Mirror proto's combined cycle-end gate from
    [delegate_cycles.ml::distribute_attesting_rewards]:
      [gets_consensus_rewards = sufficient_participation && has_revealed_nonces]
    Without this gate the harness over-credits cycle-end attesting+DAL rewards
    to bakers that proto skipped — the dominant remaining source of the +71,348
    mutez residual on the Phase 6.4 reproducer.

    Implementation: rather than re-implementing the participation/nonce-
    revelation logic in the harness (the [participation_info] RPC misses the
    nonce gate entirely), we use proto's own decision.  At the cycle-end
    block (last block of cycle K, where proto's [cycle_end] fires), proto
    emits [Lost_attesting_rewards (delegate, ...)] items in the block
    metadata for delegates that failed the gate (replacing the
    [Deposits[Baker delegate]] credit).  By scanning that metadata we
    learn EXACTLY which delegates proto skipped — no proxy needed.

    [meta] is the [full_metadata] of the cycle-end BLOCK (level L = last of
    cycle K), where [distribute_attesting_rewards K] fired during apply.
    Returns true iff the baker's [Lost_attesting_rewards] (resp.
    [Lost_dal_attesting_rewards]) item appears in the metadata's balance
    updates — i.e., proto skipped the corresponding cycle-end credit. *)
let proto_lost_attesting_for_baker (meta : Block.full_metadata)
    (baker_pkh : Signature.public_key_hash) : bool =
  let updates = Block.get_balance_updates_from_metadata meta in
  List.exists
    (fun item ->
      match item with
      | Receipt.Balance_update_item
          (Receipt.Lost_attesting_rewards (pkh, _, _), Receipt.Credited _, _)
        when Signature.Public_key_hash.equal pkh baker_pkh ->
          true
      | _ -> false)
    updates

let proto_lost_dal_for_baker (meta : Block.full_metadata)
    (baker_pkh : Signature.public_key_hash) : bool =
  let updates = Block.get_balance_updates_from_metadata meta in
  List.exists
    (fun item ->
      match item with
      | Receipt.Balance_update_item
          (Receipt.Lost_dal_attesting_rewards pkh, Receipt.Credited _, _)
        when Signature.Public_key_hash.equal pkh baker_pkh ->
          true
      | _ -> false)
    updates

(** Phase 6.6.7 / Finding 7c (2026-05-01): mirror proto's
    [delegate_cycles.ml::distribute_attesting_rewards] which credits
    attestation rewards to ALL eligible delegates at cycle-end,
    proportional to their active stake weight.  The harness's
    [inject_block_reward] handles only the per-block proposer reward;
    without this helper, non-proposer bakers (e.g. baker_2 in the Phase
    6.4 reproducer) lag proto by their share of attestation rewards.

    Proto-as-oracle for the rate ([Delegate.Rewards.attesting_reward_per_block]
    is AI-applied via [reward_from_context]) and the stake distribution
    ([Context.Delegate.stake_for_cycle] reads the same
    [get_selected_distribution] proto's [distribute_attesting_rewards]
    iterates over).  Spec-side reward distribution exercised via
    [do_reward_net], which looks up the snap from [net_selection] and
    splits the reward into baker_inc / edge_inc / stakers_inc / to_spendable
    via [do_reward_split].

    Mirrors the formula in
    [delegate_missed_attestations_storage.ml::attestation_rewards_per_cycle]
    FALSE branch (default — [all_bakers_attest_enabled = false] for the
    test parameters):
      [rewards_per_slot      = floor(attesting_reward_per_block / consensus_committee_size)]
      [expected_slots_b      = floor(active_stake_weight_b × blocks_per_cycle ×
                                       consensus_committee_size / total_active_stake_weight)]
      [attestation_rewards_b = rewards_per_slot × expected_slots_b]

    Caller invokes once per cycle-end transition, BEFORE the model's
    [do_global_tick] advances the cycle counter (mirroring proto's
    [cycle_end ctxt last_cycle] semantics: rewards distributed for the
    cycle that just ended). *)
let inject_cycle_end_attesting_rewards ?(parent : Block.t option = None)
    ?(cycle_end_meta : Block.full_metadata option = None) (env : env)
    (n : StakingModel.network_state) (blk : Block.t) :
    StakingModel.network_state tzresult Lwt.t =
  let open Lwt_result_syntax in
  let csts = env.test_constants in
  let current_cycle = Block.current_cycle blk in
  let last_cycle =
    match Cycle.pred current_cycle with Some c -> c | None -> current_cycle
  in
  (* Finding 7b sub-axis (2026-05-02): three combined facts dictate where
     the rate must be queried:
     1. [Delegate.Rewards.attesting_reward_per_block] reads
        [reward_coeff_for_current_cycle] (transient, set by [prepare]).
     2. Proto's [update_stored_rewards_at_cycle_end] (inside cycle_end)
        calls [load_reward_coeff ~cycle:(new_cycle)], replacing the
        transient with the NEW cycle's coefficient before block apply
        finishes — so the parent block's post-apply ctxt also has the
        post-update value.
     3. [Context.get_alpha_ctxt (B blk)] uses [begin_construction] which
        ADVANCES the level by +1 — so [current_level.cycle] becomes the
        next block's cycle, and [check_determined_cycle] for our
        [last_cycle] arg falls outside [ctxt_cycle, ctxt_cycle + delay]
        and returns [Q.one] as fallback.

     [Block.get_alpha_ctxt blk] (no [begin_construction]) calls [prepare]
     at the block's own level — [current_level.cycle = last_cycle], and
     [load_reward_coeff] reloads [Storage.Issuance_coeff[last_cycle]]
     into the transient.  [For_RPC.get_reward_coeff ctxt ~cycle:last_cycle]
     then reads the persistent storage directly.  Mirrors Path K's
     cycle-pinned query strategy but with the level-correct ctxt. *)
  let rate_blk = Option.value parent ~default:blk in
  let* alpha_ctxt_rate = Block.get_alpha_ctxt rate_blk in
  let* coeff =
    let*! q_res =
      Delegate.Rewards.For_RPC.get_reward_coeff
        alpha_ctxt_rate
        ~cycle:last_cycle
    in
    match Environment.wrap_tzresult q_res with
    | Ok q -> return q
    | Error _ -> return Q.one
  in
  let* attesting_reward_per_block =
    let open Lwt_result_wrap_syntax in
    let*?@ rew =
      Delegate.Rewards.For_RPC.reward_from_constants
        ~coeff
        env.test_constants
        ~reward_kind:Attesting_reward_per_block
    in
    return rew
  in
  let* alpha_ctxt = Context.get_alpha_ctxt (B blk) in
  let blocks_per_cycle_int = Int32.to_int csts.blocks_per_cycle in
  let consensus_committee_size = csts.consensus_committee_size in
  let attesting_per_block_mutez =
    Tez.to_mutez attesting_reward_per_block |> Int64.to_int
  in
  let rewards_per_slot_mutez =
    if consensus_committee_size <= 0 then 0
    else attesting_per_block_mutez / consensus_committee_size
  in
  if rewards_per_slot_mutez <= 0 then return n
  else
    (* Path J (2026-05-01): use proto's actual [total_active_stake_weight]
       (sum of staking_weight across ALL active delegates at last_cycle, not
       just env.baker_pkhs).  Earlier per-3-baker sum under-counted the
       denominator → over-credited each baker's share by ~30k mutez over
       11 cycles on the Phase 6.4 reproducer.  Mirrors proto's
       [delegate_cycles.ml::distribute_attesting_rewards] which uses
       [Delegate_sampler.stake_info_for_cycle ctxt last_cycle] →
       [total_stake_weight]. *)
    let* total_weight =
      let open Lwt_result_wrap_syntax in
      let*@ _ctxt, info =
        Stake_distribution.stake_info_for_cycle alpha_ctxt last_cycle
      in
      return (Int64.to_int info.total_stake_weight)
    in
    let* stakes_per_baker =
      List.mapi_es
        (fun i pkh ->
          let* stake =
            Context.Delegate.stake_for_cycle (B blk) last_cycle pkh
          in
          let frozen_mutez = Tez.to_mutez stake.frozen |> Int64.to_int in
          let wdel_mutez =
            Tez.to_mutez stake.weighted_delegated |> Int64.to_int
          in
          let weight = frozen_mutez + wdel_mutez in
          return (i, weight))
        env.baker_pkhs
    in
    if total_weight <= 0 then return n
    else
      let dump_on =
        match Sys.getenv_opt "STAKING_REWARD_DEBUG" with
        | Some ("1" | "true") -> true
        | _ -> false
      in
      List.fold_left_es
        (fun n_acc (i, weight) ->
          let expected_slots =
            weight * blocks_per_cycle_int * consensus_committee_size
            / total_weight
          in
          let baker_share_mutez = rewards_per_slot_mutez * expected_slots in
          if baker_share_mutez <= 0 then return n_acc
          else
            (* Phase 7 (session 41, 2026-05-04): mirror proto's
               [gets_consensus_rewards] gate by scanning the cycle-end
               block's metadata for [Lost_attesting_rewards] events.
               When the gate fails proto skips the credit; the harness
               must do the same. *)
            let baker_pkh = Stdlib.List.nth env.baker_pkhs i in
            let gated =
              match cycle_end_meta with
              | Some meta -> proto_lost_attesting_for_baker meta baker_pkh
              | None -> false
            in
            if gated then (
              if dump_on then
                Format.eprintf
                  "[reward 7c attesting GATED] cycle=%a baker=%d weight=%d \
                   share=%d skipped (Lost_attesting_rewards in cycle-end \
                   metadata)@."
                  Cycle.pp
                  last_cycle
                  i
                  weight
                  baker_share_mutez ;
              return n_acc)
            else (
              if dump_on then (
                Format.eprintf
                  "[reward 7c attesting] cycle=%a baker=%d weight=%d \
                   expected_slots=%d share=%d (rate=%d/slot)@."
                  Cycle.pp
                  last_cycle
                  i
                  weight
                  expected_slots
                  baker_share_mutez
                  rewards_per_slot_mutez ;
                (* Dump model's snap and proto's stake_for_cycle for diff
                   diagnosis. *)
                let baker_addr_b_log = nth_baker_addr i in
                let cmap = StakingModel.net_sel_lookup baker_addr_b_log n_acc in
                let snap_at_cycle =
                  List.find_opt
                    (fun (c, _) ->
                      StakingModel.Cycle.(c = n_acc.StakingModel.current_cycle))
                    cmap
                in
                match snap_at_cycle with
                | Some (_, (f, wd)) ->
                    Format.eprintf
                      "[snap diff] last_cycle=%a baker=%d model_snap_at_cur \
                       (cur=%a)=(frozen=%a wdel=%a) proto_weight=%d@."
                      Cycle.pp
                      last_cycle
                      i
                      StakingModel.Cycle.pp
                      n_acc.StakingModel.current_cycle
                      StakingModel.Mutez.pp
                      f
                      StakingModel.Mutez.pp
                      wd
                      weight
                | None ->
                    Format.eprintf
                      "[snap diff] last_cycle=%a baker=%d MODEL SNAP MISSING \
                       at cycle=%a@."
                      Cycle.pp
                      last_cycle
                      i
                      StakingModel.Cycle.pp
                      n_acc.StakingModel.current_cycle) ;
              let baker_addr_b = nth_baker_addr i in
              let {g; k; e; _} = env.params in
              let pool_before = StakingModel.net_lookup baker_addr_b n_acc in
              let self_before = pool_before.StakingModel.stk_self_stake in
              match
                StakingModel.do_reward_net
                  g
                  k
                  e
                  baker_addr_b
                  (StakingModel.Mutez.of_int baker_share_mutez)
                  n_acc
              with
              | Some n' ->
                  (if dump_on then
                     let pool_after = StakingModel.net_lookup baker_addr_b n' in
                     let self_after = pool_after.StakingModel.stk_self_stake in
                     Format.eprintf
                       "[model credit 7c att] cycle=%a baker=%d \
                        baker_inc(self_stake)=%a (self %a -> %a)@."
                       Cycle.pp
                       last_cycle
                       i
                       StakingModel.Mutez.pp
                       StakingModel.Mutez.(self_after - self_before)
                       StakingModel.Mutez.pp
                       self_before
                       StakingModel.Mutez.pp
                       self_after) ;
                  return n'
              | None ->
                  QCheck2.Test.fail_reportf
                    "inject_cycle_end_attesting_rewards: do_reward_net \
                     returned None for baker_%d share=%d"
                    i
                    baker_share_mutez))
        n
        stakes_per_baker

(** Finding 7b sub-axis closure (2026-05-02): mirror proto's
    [delegate_cycles.ml::distribute_dal_attesting_rewards] (DAL attesting
    rewards distributed at cycle-end alongside consensus attestation rewards).

    Per [delegate_cycles.ml:55-108], for each delegate:
      [expected_dal_shards = floor(active_stake_weight × number_of_shards
                                     × blocks_per_cycle / total_active_stake_weight)]
      [dal_rewards = dal_attesting_reward_per_shard × expected_dal_shards]
    paid via [Shared_stake.pay_rewards ~source:`Dal_attesting_rewards] when
    [gets_consensus_rewards && sufficient_dal_participation
     && not denounced_in_cycle].

    The harness mirrors the formula and pays unconditionally; gating refinement
    (sufficient_dal_participation, denounced_in_cycle) is deferred to a
    separate sub-axis if a residual surfaces.

    Identified as the missing path during Path A instrumentation
    (2026-05-02): proto's cycle-end credit to baker_0's own_frozen jumps
    by +2,399,956 mutez = +1,963,697 (consensus) + +436,259 (DAL); the
    harness was only mirroring the consensus half. *)
let inject_cycle_end_dal_attesting_rewards ?(parent : Block.t option = None)
    ?(cycle_end_meta : Block.full_metadata option = None) (env : env)
    (n : StakingModel.network_state) (blk : Block.t) :
    StakingModel.network_state tzresult Lwt.t =
  let open Lwt_result_syntax in
  let csts = env.test_constants in
  if not csts.dal.incentives_enable then return n
  else
    let current_cycle = Block.current_cycle blk in
    let last_cycle =
      match Cycle.pred current_cycle with Some c -> c | None -> current_cycle
    in
    (* Finding 7b sub-axis (2026-05-02): cycle-pinned coefficient query;
       see [inject_cycle_end_attesting_rewards] above for rationale. *)
    let rate_blk = Option.value parent ~default:blk in
    let* alpha_ctxt_rate = Block.get_alpha_ctxt rate_blk in
    let* coeff =
      let*! q_res =
        Delegate.Rewards.For_RPC.get_reward_coeff
          alpha_ctxt_rate
          ~cycle:last_cycle
      in
      match Environment.wrap_tzresult q_res with
      | Ok q -> return q
      | Error _ -> return Q.one
    in
    let* dal_reward_per_shard =
      let open Lwt_result_wrap_syntax in
      let*?@ rew =
        Delegate.Rewards.For_RPC.reward_from_constants
          ~coeff
          env.test_constants
          ~reward_kind:Dal_attesting_reward_per_shard
      in
      return rew
    in
    let* alpha_ctxt = Context.get_alpha_ctxt (B blk) in
    let dal_per_shard_mutez =
      Tez.to_mutez dal_reward_per_shard |> Int64.to_int
    in
    let blocks_per_cycle_int = Int32.to_int csts.blocks_per_cycle in
    let number_of_shards = csts.dal.cryptobox_parameters.number_of_shards in
    let shards_per_cycle = number_of_shards * blocks_per_cycle_int in
    if dal_per_shard_mutez <= 0 || shards_per_cycle <= 0 then return n
    else
      let* total_weight =
        let open Lwt_result_wrap_syntax in
        let*@ _ctxt, info =
          Stake_distribution.stake_info_for_cycle alpha_ctxt last_cycle
        in
        return (Int64.to_int info.total_stake_weight)
      in
      let* stakes_per_baker =
        List.mapi_es
          (fun i pkh ->
            let* stake =
              Context.Delegate.stake_for_cycle (B blk) last_cycle pkh
            in
            let frozen_mutez = Tez.to_mutez stake.frozen |> Int64.to_int in
            let wdel_mutez =
              Tez.to_mutez stake.weighted_delegated |> Int64.to_int
            in
            let weight = frozen_mutez + wdel_mutez in
            return (i, weight))
          env.baker_pkhs
      in
      if total_weight <= 0 then return n
      else
        let dump_on =
          match Sys.getenv_opt "STAKING_REWARD_DEBUG" with
          | Some ("1" | "true") -> true
          | _ -> false
        in
        List.fold_left_es
          (fun n_acc (i, weight) ->
            let expected_dal_shards =
              weight * shards_per_cycle / total_weight
            in
            let baker_dal_share = dal_per_shard_mutez * expected_dal_shards in
            if baker_dal_share <= 0 then return n_acc
            else
              (* Phase 7 (session 41, 2026-05-04): mirror proto's combined
                 DAL gate ([gets_consensus_rewards && sufficient_dal
                 _participation && not denounced]) via cycle-end metadata
                 scan for [Lost_dal_attesting_rewards] (and [Lost_attesting
                 _rewards], since the consensus gate gates DAL too). *)
              let baker_pkh = Stdlib.List.nth env.baker_pkhs i in
              let gated =
                match cycle_end_meta with
                | Some meta ->
                    proto_lost_dal_for_baker meta baker_pkh
                    || proto_lost_attesting_for_baker meta baker_pkh
                | None -> false
              in
              if gated then (
                if dump_on then
                  Format.eprintf
                    "[reward 7c dal GATED] cycle=%a baker=%d weight=%d \
                     share=%d skipped (Lost_*_attesting_rewards in cycle-end \
                     metadata)@."
                    Cycle.pp
                    last_cycle
                    i
                    weight
                    baker_dal_share ;
                return n_acc)
              else (
                if dump_on then
                  Format.eprintf
                    "[reward 7c dal] cycle=%a baker=%d weight=%d \
                     expected_shards=%d share=%d (rate=%d/shard)@."
                    Cycle.pp
                    last_cycle
                    i
                    weight
                    expected_dal_shards
                    baker_dal_share
                    dal_per_shard_mutez ;
                let baker_addr_b = nth_baker_addr i in
                let {g; k; e; _} = env.params in
                let pool_before = StakingModel.net_lookup baker_addr_b n_acc in
                let self_before = pool_before.StakingModel.stk_self_stake in
                match
                  StakingModel.do_reward_net
                    g
                    k
                    e
                    baker_addr_b
                    (StakingModel.Mutez.of_int baker_dal_share)
                    n_acc
                with
                | Some n' ->
                    (if dump_on then
                       let pool_after =
                         StakingModel.net_lookup baker_addr_b n'
                       in
                       let self_after =
                         pool_after.StakingModel.stk_self_stake
                       in
                       Format.eprintf
                         "[model credit 7c dal] cycle=%a baker=%d \
                          baker_inc(self_stake)=%a (self %a -> %a)@."
                         Cycle.pp
                         last_cycle
                         i
                         StakingModel.Mutez.pp
                         StakingModel.Mutez.(self_after - self_before)
                         StakingModel.Mutez.pp
                         self_before
                         StakingModel.Mutez.pp
                         self_after) ;
                    return n'
                | None ->
                    QCheck2.Test.fail_reportf
                      "inject_cycle_end_dal_attesting_rewards: do_reward_net \
                       returned None for baker_%d share=%d"
                      i
                      baker_dal_share))
          n
          stakes_per_baker

module ValidationMachine = struct
  open Lwt_result_syntax

  (** Phase 6.2 (session 33d): state lifted to multi-baker
      [network_state].  The block's projection check still queries
      [baker_0] only (lockstep is on baker_0's state); other bakers'
      model state is tracked via [SymbolicMachine.apply_step]'s
      network dispatch and is available for future per-baker
      lockstep extension. *)
  type t = Block.t * StakingModel.network_state

  (** Check that each baker's staking state projection matches the
      model.  A.3 Session 3 close-out (2026-04-23): in addition to
      the three aggregate fields, also verifies per-staker
      pseudotoken balances via [project_ledger] for baker_0.

      Phase 6.3 (session 33e): per-baker lockstep.  Iterates over
      all 3 bakers in [env.baker_pkhs]; each baker's projection is
      compared to its model entry [net_lookup (nth_baker_addr b) n].
      The per-staker [project_ledger] check stays scoped to baker_0
      because the ledger is only meaningful for the baker that has
      external stakers (baker_1 / baker_2 have no stakers in the
      current scenarios). *)
  let check_baker_projection blk env (b : int)
      (sigma : StakingModel.staking_state) =
    let* own_f, staked_f, shares = project_baker blk env b in
    (* Diagnostic mode (Finding 7c investigation, 2026-05-05): when
       STAKING_TOLERATE_SMALL_DRIFT is set, mismatches under
       STAKING_DRIFT_LIMIT mutez are LOGGED instead of failing.  Lets the
       reproducer continue past the bounded 3-mutez timing residual to
       reveal Finding 7c's macroscopic divergence at cycle 9. *)
    let tolerate =
      match Sys.getenv_opt "STAKING_TOLERATE_SMALL_DRIFT" with
      | Some ("1" | "true") -> true
      | _ -> false
    in
    let drift_limit =
      match Sys.getenv_opt "STAKING_DRIFT_LIMIT" with
      | Some s -> ( try int_of_string s with _ -> 100)
      | None -> 100
    in
    let check_mutez field expected actual =
      if not StakingModel.Mutez.(expected = actual) then
        let diff =
          abs
            (StakingModel.Mutez.to_int expected
            - StakingModel.Mutez.to_int actual)
        in
        if tolerate && diff <= drift_limit then
          Format.eprintf
            "[drift tolerated] baker_%d %s — model=%a proto=%a diff=%d@."
            b
            field
            StakingModel.Mutez.pp
            expected
            StakingModel.Mutez.pp
            actual
            diff
        else
          QCheck2.Test.fail_reportf
            "ValidationMachine: baker_%d %s mismatch — model=%a  proto=%a"
            b
            field
            StakingModel.Mutez.pp
            expected
            StakingModel.Mutez.pp
            actual
    in
    let check_shares field expected actual =
      if not StakingModel.Shares.(expected = actual) then
        QCheck2.Test.fail_reportf
          "ValidationMachine: baker_%d %s mismatch — model=%a  proto=%a"
          b
          field
          StakingModel.Shares.pp
          expected
          StakingModel.Shares.pp
          actual
    in
    check_mutez "stk_self_stake" sigma.StakingModel.stk_self_stake own_f ;
    check_mutez
      "stk_staked_frozen"
      sigma.StakingModel.stk_staked_frozen
      staked_f ;
    check_shares "stk_total_shares" sigma.StakingModel.stk_total_shares shares ;
    return ()

  let check_projection blk env (n : StakingModel.network_state) =
    (* Per-baker lockstep: project each of the 3 bakers in env.bakers
       and compare to the corresponding model entry.  baker_1 /
       baker_2 typically have empty bakers (no stake activity in our
       scenarios), so their projection equality is a structural check
       that the model didn't accidentally write into them. *)
    let n_bakers = List.length env.baker_pkhs in
    let* () =
      List.fold_left_es
        (fun () b ->
          let baker_state = StakingModel.net_lookup (nth_baker_addr b) n in
          check_baker_projection blk env b baker_state)
        ()
        (Stdlib.List.init n_bakers (fun b -> b))
    in
    (* Per-staker pseudotoken ledger check, scoped to baker_0 (only
       baker with external stakers in current scenarios). *)
    let sigma_0 = StakingModel.net_lookup baker_addr n in
    let* per_staker = project_ledger blk env in
    List.iter
      (fun (addr, proto_bal) ->
        let model_bal =
          StakingModel.staker_lookup addr sigma_0.StakingModel.stk_ledger
        in
        if not StakingModel.Shares.(model_bal = proto_bal) then
          QCheck2.Test.fail_reportf
            "ValidationMachine: baker_0 stk_ledger[%s] mismatch — model=%a  \
             proto=%a"
            (String.concat "," (Stdlib.List.map string_of_int addr))
            StakingModel.Shares.pp
            model_bal
            StakingModel.Shares.pp
            proto_bal)
      per_staker ;
    return ()

  (** Runtime check of the model's well-formedness invariants.

      This corresponds to the [model_wf] proposition proved preserved by
      every transition in [ConsensusStakingModel.v] (Qed).  Any violation
      observed at runtime means either (a) the spec drifted from what the
      extracted model computes, (b) a bug has entered the
      extraction/facade, or (c) the scenario hit an un-handled edge.
      Running this after every step is a belt-and-suspenders guard that
      fails loudly rather than masking a subtler projection mismatch. *)
  let check_model_wf (n : StakingModel.network_state) =
    let sigma = StakingModel.net_lookup baker_addr n in
    let bad fmt = QCheck2.Test.fail_reportf ("model_wf violation: " ^^ fmt) in
    let module M = StakingModel.Mutez in
    let module S = StakingModel.Shares in
    let module C = StakingModel.Cycle in
    let module P = StakingModel.Pct in
    if M.(sigma.StakingModel.stk_staked_frozen < zero) then
      bad "stk_staked_frozen = %a < 0" M.pp sigma.StakingModel.stk_staked_frozen ;
    if S.(sigma.StakingModel.stk_total_shares < zero) then
      bad "stk_total_shares = %a < 0" S.pp sigma.StakingModel.stk_total_shares ;
    if M.(sigma.StakingModel.stk_self_stake < zero) then
      bad "stk_self_stake = %a < 0" M.pp sigma.StakingModel.stk_self_stake ;
    (* Stage A+C (2026-04-30): cycle moved to network_state. *)
    if C.(n.StakingModel.current_cycle < zero) then
      bad "current_cycle = %a < 0" C.pp n.StakingModel.current_cycle ;
    (* Share-supply invariant: no shares implies no frozen tez.  The reverse
       direction (sf > 0 ⇒ ts > 0) does NOT hold: a fully slashed pool
       leaves [sf = 0, ts > 0], handled explicitly by the spec's
       [do_request_unstake] Sub-case A ("burn shares, zero-tez"). *)
    let sf = sigma.StakingModel.stk_staked_frozen in
    let ts = sigma.StakingModel.stk_total_shares in
    if S.(ts = zero) && M.(sf > zero) then
      bad "stk_total_shares = 0 but stk_staked_frozen = %a > 0" M.pp sf ;
    (* slash_hist entries are percentages in [0, 10000] (= [0%, 100%] at
       0.01% precision).  Finding 7m closure (session 59, 2026-05-06). *)
    let pct100 = P.of_int 10000 in
    List.iter
      (fun (k, p) ->
        if P.(p < zero) || P.(pct100 < p) then
          bad "stk_slash_hist[%a] = %a outside [0, 10000]" C.pp k P.pp p)
      sigma.StakingModel.stk_slash_hist ;
    (* pending slash entries are nonneg percentages.  F-12 closure
       (2026-05-08): pending entry is [(cycle, (slash_pct, is_self))];
       the bool is structural. *)
    List.iter
      (fun (k, (p, _is_self)) ->
        if P.(p < zero) then bad "stk_pending[%a] = %a < 0" C.pp k P.pp p)
      sigma.StakingModel.stk_pending ;
    (* Unstake queue entries have nonneg cycle and tez. *)
    List.iter
      (fun r ->
        if M.(r.StakingModel.ureq_tez < zero) then
          bad "ureq_tez = %a < 0" M.pp r.StakingModel.ureq_tez ;
        if C.(r.StakingModel.ureq_cycle < zero) then
          bad "ureq_cycle = %a < 0" C.pp r.StakingModel.ureq_cycle)
      sigma.StakingModel.stk_queue

  let apply_step env ((blk, n) : t) (s : step) : t tzresult Lwt.t =
    let pool0 = StakingModel.net_lookup baker_addr n in
    match s with
    | Denounce _ | DenounceCurrent ->
        let* () = dump_baker_trace env blk n "denounce_start" in
        let n_post_sym = SymbolicMachine.apply_step env n s in
        let* tx_op =
          Op.transaction
            (B blk)
            ~fee:Tez.zero
            env.baker
            env.baker
            (Tez.of_mutez_exn 1L)
        in
        let baker_policy =
          Block.By_account_with_minimal_round (env.baker_pkh, 0)
        in
        let need_att = env.test_constants.consensus_threshold_size > 0 in
        let* fork_a =
          if need_att then
            bake_one_with_attestations ~operation:(Some tx_op) baker_policy blk
          else Block.bake ~policy:baker_policy ~operation:tx_op blk
        in
        let* fork_b =
          if need_att then bake_one_with_attestations baker_policy blk
          else Block.bake ~policy:baker_policy blk
        in
        let bh1, bh2 = order_block_headers fork_a.header fork_b.header in
        let op = Op.double_baking (B blk) bh1 bh2 in
        let second_policy =
          Block.By_account_with_minimal_round (env.second_baker_pkh, 0)
        in
        let* blk' =
          if need_att then
            bake_one_with_attestations ~operation:(Some op) second_policy blk
          else Block.bake ~policy:second_policy ~operation:op blk
        in
        (* Phase 6.6.7 / Finding 7c (2026-05-01): cycle-end attesting reward
           injection if this bake crossed a cycle boundary.  Finding 7b
           sub-axis (2026-05-02): also mirror DAL attesting rewards. *)
        let* n_with_attesting =
          if Cycle.(Block.current_cycle blk' > Block.current_cycle blk) then
            let* n1 =
              inject_cycle_end_attesting_rewards
                ~parent:(Some blk)
                env
                n_post_sym
                blk'
            in
            inject_cycle_end_dal_attesting_rewards
              ~parent:(Some blk)
              env
              n1
              blk'
          else return n_post_sym
        in
        (* Phase 6.6.2.b: inject per-block reward for the chain block
           (fork_a / fork_b are off-chain — no reward). *)
        let* n' =
          inject_block_reward ~parent:(Some blk) env n_with_attesting blk'
        in
        let pool0' = StakingModel.net_lookup baker_addr n' in
        check_model_wf n' ;
        Coverage_probe.record n'.StakingModel.current_cycle pool0' ;
        let* () = dump_baker_trace env blk' n' "denounce_end" in
        let* () = check_projection blk' env n' in
        return (blk', n')
    | DenounceAttestation (m, nslots) ->
        (* S17 closure (session 58, 2026-05-06): Double_attestation
           denunciation with [n = nslots] attester slots.
           Test author specifies [nslots]; this code verifies it
           matches proto's actual [total_rights_denounced] for
           [baker_pkh] at the misbehaviour level (= [fork_a.level]),
           failing the test with a clear diagnostic if not.

           Chain progression: 2 levels (was 1 for Double_baking).
           [fork_a] (canonical, level blk+1, baker_pkh's tx-bearing
           bake) carries the attested payload.  [fork_b] (alternative,
           same level, no tx) provides the conflicting payload.
           [blk'] (canonical, level blk+2, second_baker, contains the
           [Op.double_attestation] evidence op) closes the chain.
           Per-block + cycle-end reward injection runs on both
           canonical bakes.  See JOURNAL §session 58 for design
           rationale and the alternative TC_P5-max unit-style pin
           (`test_staking_proto_conformance.ml::tc_p5_da_max_votes`)
           which covers the [n = N] formula endpoint without chain
           bake. *)
        let _ = m in
        let* () = dump_baker_trace env blk n "denounce_att_start" in
        let n_post_sym = SymbolicMachine.apply_step env n s in
        let* tx_op =
          Op.transaction
            (B blk)
            ~fee:Tez.zero
            env.baker
            env.baker
            (Tez.of_mutez_exn 1L)
        in
        let baker_policy =
          Block.By_account_with_minimal_round (env.baker_pkh, 0)
        in
        let need_att = env.test_constants.consensus_threshold_size > 0 in
        let* fork_a =
          if need_att then
            bake_one_with_attestations ~operation:(Some tx_op) baker_policy blk
          else Block.bake ~policy:baker_policy ~operation:tx_op blk
        in
        let* fork_b =
          if need_att then bake_one_with_attestations baker_policy blk
          else Block.bake ~policy:baker_policy blk
        in
        (* fork_a is canonical (level blk+1).  Inject per-block + cycle-
           end rewards in lockstep with the proto-side bake. *)
        let* n_post_fork_a_attesting =
          if Cycle.(Block.current_cycle fork_a > Block.current_cycle blk) then
            let* n1 =
              inject_cycle_end_attesting_rewards
                ~parent:(Some blk)
                env
                n_post_sym
                fork_a
            in
            inject_cycle_end_dal_attesting_rewards
              ~parent:(Some blk)
              env
              n1
              fork_a
          else return n_post_sym
        in
        let* n_post_fork_a =
          inject_block_reward
            ~parent:(Some blk)
            env
            n_post_fork_a_attesting
            fork_a
        in
        (* Verify proto's actual attesting power for baker_pkh at the
           misbehaviour level matches the test author's specified
           [nslots].  Fail loudly otherwise — drift here would silently
           desync spec's [Double_attestation n] from proto's
           [total_rights_denounced]. *)
        let* n_actual_int64 =
          Context.get_attesting_power_for_delegate (B fork_a) env.baker_pkh
        in
        let n_actual = Int64.to_int n_actual_int64 in
        if n_actual <> nslots then
          QCheck2.Test.fail_reportf
            "DenounceAttestation: proto's attesting power for baker_0 at \
             level %ld is %d, but test specified n=%d.  Adjust the test \
             scenario to use the slot-lottery's actual outcome (or fix the \
             scenario's bake count to land at a level where baker_0 has the \
             expected slot count)."
            (Block.current_level fork_a)
            n_actual
            nslots ;
        (* baker_0 attests both forks — the misbehaviour.  Order by
           operation hash per proto's
           [Operation_hash.(op1 < op2)] requirement (validate.ml:2169-2174);
           wrong order yields [Invalid_denunciation kind] = "Malformed
           double-attestation evidence". *)
        let* att_raw_a =
          Op.raw_attestation ~manager_pkh:env.baker_pkh fork_a
        in
        let* att_raw_b =
          Op.raw_attestation ~manager_pkh:env.baker_pkh fork_b
        in
        let att_a, att_b =
          if
            Operation_hash.compare
              (Operation.hash att_raw_a)
              (Operation.hash att_raw_b)
            < 0
          then (att_raw_a, att_raw_b)
          else (att_raw_b, att_raw_a)
        in
        let dbl_att_op = Op.double_attestation (B blk) att_a att_b in
        let second_policy =
          Block.By_account_with_minimal_round (env.second_baker_pkh, 0)
        in
        let* blk' =
          if need_att then
            bake_one_with_attestations
              ~operation:(Some dbl_att_op)
              second_policy
              fork_a
          else Block.bake ~policy:second_policy ~operation:dbl_att_op fork_a
        in
        (* blk' is canonical (level blk+2).  Inject per-block +
           cycle-end rewards. *)
        let* n_post_blk'_attesting =
          if
            Cycle.(Block.current_cycle blk' > Block.current_cycle fork_a)
          then
            let* n1 =
              inject_cycle_end_attesting_rewards
                ~parent:(Some fork_a)
                env
                n_post_fork_a
                blk'
            in
            inject_cycle_end_dal_attesting_rewards
              ~parent:(Some fork_a)
              env
              n1
              blk'
          else return n_post_fork_a
        in
        let* n' =
          inject_block_reward
            ~parent:(Some fork_a)
            env
            n_post_blk'_attesting
            blk'
        in
        let pool0' = StakingModel.net_lookup baker_addr n' in
        check_model_wf n' ;
        Coverage_probe.record n'.StakingModel.current_cycle pool0' ;
        let* () = dump_baker_trace env blk' n' "denounce_att_end" in
        let* () = check_projection blk' env n' in
        return (blk', n')
    | TickCycle ->
        (* Phase 6.6.2.b: bake one block at a time so per-block reward
           injection can call inject_block_reward.  Replaces
           [Block.bake_until_n_cycle_end ~policy 1 blk] with a manual
           loop targeting the same end-of-cycle (current_cycle + 1). *)
        let bake_policy : Block.baker_policy =
          if pool0.StakingModel.stk_forbidden then
            Block.By_account_with_minimal_round (env.second_baker_pkh, 0)
          else By_round 0
        in
        if
          match Sys.getenv_opt "STAKING_FINDING_7C_TRACE" with
          | Some ("1" | "true") -> true
          | _ -> false
        then
          Format.eprintf
            "[7c trace] TickCycle: cycle=%a forbidden=%b pending_count=%d \
             policy=%s level_pre=%ld@."
            Cycle.pp
            (Block.current_cycle blk)
            pool0.StakingModel.stk_forbidden
            (List.length pool0.StakingModel.stk_pending)
            (if pool0.StakingModel.stk_forbidden then "second_baker"
             else "By_round 0")
            (Block.current_level blk) ;
        let* () = dump_baker_trace env blk n "tickcycle_start" in
        let target_cycle = Cycle.succ (Block.current_cycle blk) in
        let need_attestations =
          env.test_constants.consensus_threshold_size > 0
        in
        (* Track [blk_prev] (the parent of the most recently baked block) so
           the cycle-end-attesting-rewards injection can query AI rates from
           the cycle-end block's PARENT ctxt — i.e., the second-to-last
           block of the OLD cycle, where the AI coefficient stored for the
           OLD cycle has not yet been displaced by [update_stored_rewards_
           at_cycle_end]'s write for the NEW cycle.  Finding 7b sub-axis
           (2026-05-02).
           Phase 7 follow-up (session 42, 2026-05-04): also track [prev_meta]
           so cycle-end injections fired during multi-block bake_loops
           can scan the cycle-end block's metadata for [Lost_attesting_
           rewards].  Without this, baker_1 at cycle 4→5 crossing
           over-credits by ~37,652 mutez (= the un-gated full attesting+dal
           share) since proto's [Lost_*_rewards] events for cycle 4 fire
           in level=59's metadata which the scenario was throwing away. *)
        let rec bake_loop blk_prev blk_acc prev_meta n_acc =
          if Cycle.(Block.current_cycle blk_acc >= target_cycle) then
            return (blk_prev, blk_acc, prev_meta, n_acc)
          else
            let* blk_next, meta_next =
              if need_attestations then
                bake_one_with_attestations_meta bake_policy blk_acc
              else Block.bake_with_metadata ~policy:bake_policy blk_acc
            in
            (* Finding 7g diagnostic: dump proto's per-block credits so
               we can compare to spec's [model credit] events. *)
            dump_proto_per_block_credits env blk_next meta_next ;
            let cycle_crossed_inner =
              Cycle.(Block.current_cycle blk_next > Block.current_cycle blk_acc)
            in
            let* n_after_reward =
              inject_block_reward ~parent:(Some blk_acc) env n_acc blk_next
            in
            (* If this bake crossed a cycle boundary, [prev_meta] (the
               metadata of [blk_acc]) holds proto's cycle_end Lost events
               for the just-finished cycle — pass it to the inject helpers
               so they can gate per-baker credits.  Mirrors the build()
               [bake_with_model] pattern. *)
            let cycle_end_meta =
              if cycle_crossed_inner then Some prev_meta else None
            in
            let* n_after_attesting =
              if cycle_crossed_inner then
                let* n1 =
                  inject_cycle_end_attesting_rewards
                    ~parent:(Some blk_acc)
                    ~cycle_end_meta
                    env
                    n_after_reward
                    blk_next
                in
                inject_cycle_end_dal_attesting_rewards
                  ~parent:(Some blk_acc)
                  ~cycle_end_meta
                  env
                  n1
                  blk_next
              else return n_after_reward
            in
            let* () =
              dump_baker_trace env blk_next n_after_attesting "post_block"
            in
            bake_loop blk_acc blk_next meta_next n_after_attesting
        in
        (* Bake an initial block with metadata to seed [prev_meta] for the
           bake_loop.  We do not actually use this metadata (no cycle
           crossing happens BEFORE the first baked block of the loop), but
           the loop expects a [prev_meta] argument. *)
        let* blk_seed, meta_seed =
          if need_attestations then
            bake_one_with_attestations_meta bake_policy blk
          else Block.bake_with_metadata ~policy:bake_policy blk
        in
        dump_proto_per_block_credits env blk_seed meta_seed ;
        let cycle_crossed_seed =
          Cycle.(Block.current_cycle blk_seed > Block.current_cycle blk)
        in
        let* n_seed_reward =
          inject_block_reward ~parent:(Some blk) env n blk_seed
        in
        let* n_seed =
          if cycle_crossed_seed then
            (* Edge case: the very first bake of the TickCycle step crosses
               a cycle boundary.  No previous metadata exists on the
               scenario side, so we cannot gate.  This shouldn't happen in
               practice for TickCycle since [target_cycle = current + 1]
               and we only enter here when the loop body would run. *)
            let* n1 =
              inject_cycle_end_attesting_rewards
                ~parent:(Some blk)
                env
                n_seed_reward
                blk_seed
            in
            inject_cycle_end_dal_attesting_rewards
              ~parent:(Some blk)
              env
              n1
              blk_seed
          else return n_seed_reward
        in
        let* blk_parent_of_final, blk', _last_meta, n_after_bakes =
          if Cycle.(Block.current_cycle blk_seed >= target_cycle) then
            return (blk, blk_seed, meta_seed, n_seed)
          else bake_loop blk_seed blk_seed meta_seed n_seed
        in
        let _ = blk_parent_of_final in
        let* () = dump_baker_trace env blk' n_after_bakes "post_bakes" in
        (* The bake_loop itself injects cycle-end attesting+dal credits
           at each cycle boundary it crosses (gated on [prev_meta]'s
           [Lost_*_rewards] events).  No additional cycle-end injection
           is needed here. *)
        let n_with_attesting = n_after_bakes in
        let* () = dump_baker_trace env blk' n_with_attesting "post_attesting" in
        (* Apply the model's TickCycle (advances current_cycle, applies
           pending slashes etc.) AFTER all per-block rewards AND
           cycle-end attesting rewards have been credited — matches
           proto's "rewards accrue, then cycle ends". *)
        let _ = n_with_attesting in
        let n' = SymbolicMachine.apply_step env n_with_attesting s in
        (* Finding 7d closure (session 43, 2026-05-04): the β
           [override_snap_at_cycle_from_proto] previously installed here
           is RETRACTED.  The spec now tracks [stk_min_delegated_in_cycle]
           explicitly (cycle-end reset at [tick_baker_cycle_end], min-update
           on [do_stake]'s [delta / W] decrement to [stk_delegated]) and
           [snap_value]'s wdel component reads the min, so the model
           independently computes proto's [stake_for_cycle] semantics
           without the proto-as-oracle observation. *)
        let pool0' = StakingModel.net_lookup baker_addr n' in
        check_model_wf n' ;
        Coverage_probe.record n'.StakingModel.current_cycle pool0' ;
        let* () = dump_baker_trace env blk' n' "tickcycle_end" in
        let* () = check_projection blk' env n' in
        return (blk', n')
    | _ ->
        let n_post_sym = SymbolicMachine.apply_step env n s in
        let bake_policy : Block.baker_policy =
          if pool0.StakingModel.stk_forbidden then
            Block.By_account_with_minimal_round (env.second_baker_pkh, 0)
          else By_round 0
        in
        let* blk' = ConcreteMachine.apply_step env bake_policy blk s in
        (* Phase 6.6.7 / Finding 7c (2026-05-01): cycle-end attesting reward
           injection if this single-block bake crossed a cycle boundary
           (e.g., ExternalStake at first block of a new cycle, where proto's
           cycle_end runs distribute_attesting_rewards for the cycle that
           just ended).  Finding 7b sub-axis (2026-05-02): also mirror DAL
           attesting rewards. *)
        let* n_with_attesting =
          if Cycle.(Block.current_cycle blk' > Block.current_cycle blk) then
            let* n1 =
              inject_cycle_end_attesting_rewards
                ~parent:(Some blk)
                env
                n_post_sym
                blk'
            in
            inject_cycle_end_dal_attesting_rewards
              ~parent:(Some blk)
              env
              n1
              blk'
          else return n_post_sym
        in
        let* n' =
          inject_block_reward ~parent:(Some blk) env n_with_attesting blk'
        in
        let pool0' = StakingModel.net_lookup baker_addr n' in
        check_model_wf n' ;
        Coverage_probe.record n'.StakingModel.current_cycle pool0' ;
        let* () = check_projection blk' env n' in
        return (blk', n')

  let run env steps init =
    List.fold_left_es (fun state s -> apply_step env state s) init steps
end

(* =========================================================================
   Build: construct initial (Block.t * staking_state) from specs
   ========================================================================= *)

(** Set up the initial state:
    1. Two bootstrap bakers (via Context.init_with_constants2).
       The second baker is passive (does not stake) but bakes blocks when
       the primary baker is forbidden after a Denounce.
    2. Fund + reveal + delegate the staker account.
    3. Baker sets delegate parameters (L=params.l, edge=0).
    4. Wait [delegate_parameters_activation_delay + 1] cycles.
    5. Baker self-stakes [specs.baker_self_stake].
    6. Staker externally stakes [specs.staker_amount].
    7. Synchronize model state with the current block cycle.
    8. Verify initial projection. *)
let build ?params ?(test_constants = test_constants)
    ?(rng_seed = 0x5748_494E_4745) (* "WHINGE" — arbitrary fixed seed *)
    (specs : specs) :
    (Block.t * StakingModel.network_state * env) tzresult Lwt.t =
  let open Lwt_result_syntax in
  (* Finding 7h closure (session 48, 2026-05-05): default to deriving
     [params] from [test_constants] so the model and proto consume the
     same parameter record by construction.  Callers that explicitly
     pass [~params] keep their existing semantics (backward compat),
     but new tests should omit [~params] to inherit the auto-derived
     record.  See [params_of_constants] above for the field mapping. *)
  let params =
    match params with Some p -> p | None -> params_of_constants test_constants
  in
  (* Session 29 (2026-04-23): deterministic RNG state threaded through
     EVERY account-generating call so AFL sees reproducible coverage
     bitmaps.  Includes both the bootstrap bakers (via
     [Account.generate_accounts]) and the external stakers (via
     [Account.new_account] below).  The default
     [Context.init_with_constants_n] uses [Random.State.make_self_init]
     by default — we inline its logic here so we can thread [rng_state].

     STAKING_UNSEEDED=1 overrides the default seed with a fresh
     [Random.State.make_self_init ()], reproducing the pre-session-29
     non-deterministic harness behaviour.  Used by BENCHMARK_POLICY.md
     row 5 (Monolith-AFL, unseeded) to get a direct comparison row
     against the seeded variant without reverting code. *)
  let rng_state =
    match Sys.getenv_opt "STAKING_UNSEEDED" with
    | Some "1" -> Random.State.make_self_init ()
    | _ -> Random.State.make [|rng_seed|]
  in
  (* 1. Initialize with THREE bootstrap bakers (Ed25519).
     baker (idx 0): primary baker — performs all staking operations and
        can be forbidden after Denounce.
     second_baker (idx 1): secondary baker — bakes blocks whenever the
        primary is forbidden.
     third_baker (idx 2): tertiary baker — Phase 6.1 (session 33c)
        addition for multi-baker scenarios where a staker re-delegates
        to a *different* baker via [SetDelegate (i, 2)].  Not used as
        a baking policy target; only as a delegation destination. *)
  (* Finding 7e (2026-05-05): bootstrap 4 bakers (was 3) so the consensus
     threshold (= committee × 2/3 + 1) still holds after denouncing one.
     Finding 7i (session 49, 2026-05-05): bumped 4 → 7 to absorb the
     per-level slot-lottery variance.  With N=4 each baker holds an
     expected 67/4 ≈ 17 slots but the binomial variance lets one baker
     reach 26 slots on a worst-case level (saw this at level 140 of the
     Phase 6.4 reproducer cycle 11).  When the forbidden baker draws
     such a level, filtering its 26 slots leaves 41 < 45 quorum and
     [Block.bake] fails with "Wrong number of attestations".  N=7 drops
     expected to ~9.5 with worst-case ~18, leaving ≥ 49 attesting slots
     for any single forbidden baker.  The 3 extra bootstrap accounts
     are stake-only (not in [env.baker_pkhs] / [baker_addrs]); they
     never bake under the post-Denounce policy and their rewards are
     untracked by the model — but [check_projection] only iterates
     [env.baker_pkhs], so they don't perturb lockstep on the 4 tracked
     bakers. *)
  let*? bootstrap_accts =
    Account.generate_accounts ~algo:Signature.Ed25519 ~rng_state 7
  in
  let bootstrap_contracts =
    List.map
      (fun a -> Alpha_context.Contract.Implicit a.Account.pkh)
      bootstrap_accts
  in
  let bootstrap_accounts = Account.make_bootstrap_accounts bootstrap_accts in
  let parameters =
    Tezos_protocol_alpha_parameters.Default_parameters.parameters_of_constants
      ~bootstrap_accounts
      test_constants
  in
  let* blk = Block.genesis_with_parameters parameters in
  (* Path M (2026-05-01): when [consensus_threshold_size > 0], every block
     bake in build() must include parent-block attestations or [Block.bake]
     fails the apply quorum check.  Local helper threads attestation
     injection through the build-phase bakes uniformly. *)
  let need_att = test_constants.consensus_threshold_size > 0 in
  let bake_setup ?operation ?operations blk =
    let bake_plain () =
      match (operation, operations) with
      | Some op, None -> Block.bake_with_metadata ~operation:op blk
      | None, Some ops -> Block.bake_with_metadata ~operations:ops blk
      | None, None -> Block.bake_with_metadata blk
      | Some _, Some _ ->
          invalid_arg "bake_setup: pass operation OR operations, not both"
    in
    let level = Block.current_level blk in
    (* Attest the parent block [blk] (level L) when producing block at L+1.
       Proto's [check_attesting_power] requires attestations only when the
       output level's position-in-protocol > 1, i.e. output level >= 3 (with
       first_level_of_protocol = 1) → input level >= 2.  Below that, plain
       bake.  Attempting [Op.attestation] on level <= 1 yields "Unexpected
       attestation in block." *)
    (match Sys.getenv_opt "STAKING_PHASE64_TRACE" with
    | Some ("1" | "true") ->
        Format.eprintf "[bake_setup pre] level=%ld need_att=%b@." level need_att
    | _ -> ()) ;
    if (not need_att) || Int32.compare level 1l < 0 then bake_plain ()
    else
      let* attesters = Context.get_attesters (B blk) in
      let attesting_slots =
        Stdlib.List.map Op.attesting_slot_of_attester attesters
      in
      (* Finding 7c (2026-05-05): filter forbidden delegates from attesting
         slots to avoid proto's [Forbidden_delegate] error when the
         harness's [bake_setup] would inject an attestation from a
         recently denounced baker. *)
      let* attesting_slots =
        filter_non_forbidden_attesting_slots blk attesting_slots
      in
      (match Sys.getenv_opt "STAKING_PHASE64_TRACE" with
      | Some ("1" | "true") ->
          Format.eprintf
            "[bake_setup attest] level=%ld attesters=%d@."
            level
            (Stdlib.List.length attesting_slots)
      | _ -> ()) ;
      let* attestations =
        List.map_es
          (fun attesting_slot -> Op.attestation ~attesting_slot blk)
          attesting_slots
      in
      let ops_user =
        match (operation, operations) with
        | Some op, None -> [op]
        | None, Some ops -> ops
        | None, None -> []
        | Some _, Some _ ->
            invalid_arg "bake_setup: pass operation OR operations, not both"
      in
      (* Pass 0 (attestations) before pass 3 (manager). *)
      Block.bake_with_metadata ~operations:(attestations @ ops_user) blk
  in
  (* Phase 6.6.7 (2026-05-01): [bake_until_n_cycle_end_with_att] removed —
     replaced by per-block [bake_with_model] loop that injects per-block
     reward + cycle-end attesting reward into the model in lockstep with
     proto.  See step 4 below. *)
  let bakers_contracts = bootstrap_contracts in
  let baker, second_baker, third_baker, fourth_baker =
    match bakers_contracts with
    | b1 :: b2 :: b3 :: b4 :: _ -> (b1, b2, b3, b4)
    | _ -> assert false
  in
  let* baker_acct = Context.Contract.manager (B blk) baker in
  let baker_pkh = baker_acct.pkh in
  let* second_baker_acct = Context.Contract.manager (B blk) second_baker in
  let second_baker_pkh = second_baker_acct.pkh in
  let* third_baker_acct = Context.Contract.manager (B blk) third_baker in
  let third_baker_pkh = third_baker_acct.pkh in
  let* fourth_baker_acct = Context.Contract.manager (B blk) fourth_baker in
  let fourth_baker_pkh = fourth_baker_acct.pkh in
  (* 2. Fund + reveal N stakers (A.3 Session 3, 2026-04-23).
     Each staker gets [specs.staker_amount + 10B mutez] buffer so they can
     ExternalStake multiple times across scenario steps.  [staker 0] is the
     historical single staker; additional indices are provisioned for the
     multi-staker proto-conformance scenarios.

     Session 29 (2026-04-23): seed the RNG used by [Account.new_account]
     deterministically so every scenario built with the same [rng_seed]
     produces the same staker pkh/sk pairs.  Without this, AFL sees
     "instability during calibration" because identical fuzz inputs
     generate different pkh → different contract addresses → different
     Merkle roots → different coverage bitmap.  The bakeoff_stateful
     harness uses the default seed; for AFL-guided fuzzing the
     deterministic build is required.  [rng_state] is already bound
     at the top of [build]; re-using the same (mutated) state here so
     stakers draw fresh entropy after the bootstrap bakers consumed
     some. *)
  let stakers_acct =
    Stdlib.List.init n_stakers (fun _ -> Account.new_account ~rng_state ())
  in
  let stakers =
    List.map (fun (a : Account.t) -> Contract.Implicit a.pkh) stakers_acct
  in
  let staker_fund = specs.staker_amount + 10_000_000_000 in
  let staker = Stdlib.List.hd stakers in
  (* Phase 6.6.7 (2026-05-01) Fix B-faithful: construct env BEFORE the
     bake chain so [inject_block_reward] / [inject_cycle_end_attesting_
     rewards] can run on every warm-up block, evolving the model state
     in lockstep with proto.  Replaces Stage D(b)'s [do_global_tick
     rho=0] fan-out (which produced uniform snap_map values across
     cycles — the cause of Finding 7b's historical-snap-seeding
     sub-axis residual surfaced in session 39 post-N6). *)
  let env =
    {
      baker;
      baker_pkh;
      second_baker_pkh;
      third_baker_pkh;
      bakers = [baker; second_baker; third_baker; fourth_baker];
      baker_pkhs =
        [baker_pkh; second_baker_pkh; third_baker_pkh; fourth_baker_pkh];
      stakers;
      stakers_acct;
      params;
      test_constants;
    }
  in
  (* Seed model from proto at genesis (level=1, cycle=0).  All 3
     bootstrap bakers have own_frozen = Account.default_initial_staked_
     balance, staked_frozen = 0, delegated = (account_balance −
     own_frozen).  Plus seed snap_map[0..RD−1] from proto's stake_for_
     cycle(0) (proto duplicates the bootstrap snap across the rd-window
     at genesis), so the spec's [do_reward_split] reads non-empty snap
     entries during cycles before the first [do_global_tick] write
     (which lands at [cycle + RightsDelay] per Phase 6.6.7's Fix A
     offset). *)
  let* n_genesis =
    let* own_0, staked_0, ts_0 = project_baker blk env 0 in
    let* raw_0, raw_min_0 = query_baker_raw_delegated env blk 0 in
    let* _, wdel_0 = query_baker_stake_split env blk 0 in
    let* per_staker_balances = project_ledger blk env in
    let initial_ledger =
      List.fold_left
        (fun ledger (addr, shares) ->
          StakingModel.staker_update addr shares ledger)
        StakingModel.initial_staking_state.stk_ledger
        per_staker_balances
    in
    let initial_delegated_set =
      if StakingModel.Mutez.(staked_0 > zero) then [staker_addr] else []
    in
    (* Option B (2026-05-04): seed stk_delegated with proto's RAW
       delegated_balance and stk_min_delegated_in_cycle with proto's
       min_delegated_in_current_cycle.  Selection-side seeding still
       uses weighted_delegated (= proto's stored stake_for_cycle.wdel)
       because that's what proto's net_selection actually contains. *)
    (* Option B + stk_snap_min (2026-05-04): seed stk_snap_min with the
       same raw min — at build time, no cycle-end has fired yet, so the
       snap-archive matches the running min.  The first
       [tick_baker_cycle_end] will overwrite stk_snap_min with the captured
       cycle-end value. *)
    let pool_0 =
      StakingModel.
        {
          initial_staking_state with
          stk_self_stake = own_0;
          stk_staked_frozen = staked_0;
          stk_total_shares = ts_0;
          stk_ledger = initial_ledger;
          stk_delegated_set = initial_delegated_set;
          stk_delegated = raw_0;
          stk_min_delegated_in_cycle = raw_min_0;
          stk_snap_min = raw_min_0;
        }
    in
    let* own_1, staked_1, ts_1 = project_baker blk env 1 in
    let* raw_1, raw_min_1 = query_baker_raw_delegated env blk 1 in
    let* _, wdel_1 = query_baker_stake_split env blk 1 in
    let pool_1 =
      StakingModel.
        {
          initial_staking_state with
          stk_self_stake = own_1;
          stk_staked_frozen = staked_1;
          stk_total_shares = ts_1;
          stk_delegated = raw_1;
          stk_min_delegated_in_cycle = raw_min_1;
          stk_snap_min = raw_min_1;
        }
    in
    let* own_2, staked_2, ts_2 = project_baker blk env 2 in
    let* raw_2, raw_min_2 = query_baker_raw_delegated env blk 2 in
    let* _, wdel_2 = query_baker_stake_split env blk 2 in
    let pool_2 =
      StakingModel.
        {
          initial_staking_state with
          stk_self_stake = own_2;
          stk_staked_frozen = staked_2;
          stk_total_shares = ts_2;
          stk_delegated = raw_2;
          stk_min_delegated_in_cycle = raw_min_2;
          stk_snap_min = raw_min_2;
        }
    in
    (* Finding 7e (2026-05-05): 4th baker, lowers per-baker slot share so
       denouncing one keeps attestation count above quorum. *)
    let* own_3, staked_3, ts_3 = project_baker blk env 3 in
    let* raw_3, raw_min_3 = query_baker_raw_delegated env blk 3 in
    let* _, wdel_3 = query_baker_stake_split env blk 3 in
    let pool_3 =
      StakingModel.
        {
          initial_staking_state with
          stk_self_stake = own_3;
          stk_staked_frozen = staked_3;
          stk_total_shares = ts_3;
          stk_delegated = raw_3;
          stk_min_delegated_in_cycle = raw_min_3;
          stk_snap_min = raw_min_3;
        }
    in
    let n_empty =
      {
        StakingModel.bakers = [];
        current_cycle = StakingModel.Cycle.zero;
        net_selection = [];
        net_consensus = [] (* F-22+F-23 closure (2026-05-08) *);
      }
    in
    let n = StakingModel.net_update baker_addr pool_0 n_empty in
    let n = StakingModel.net_update (nth_baker_addr 1) pool_1 n in
    let n = StakingModel.net_update (nth_baker_addr 2) pool_2 n in
    let n = StakingModel.net_update (nth_baker_addr 3) pool_3 n in
    let pool_data =
      [
        (baker_addr, own_0, staked_0, wdel_0);
        (nth_baker_addr 1, own_1, staked_1, wdel_1);
        (nth_baker_addr 2, own_2, staked_2, wdel_2);
        (nth_baker_addr 3, own_3, staked_3, wdel_3);
      ]
    in
    let rd = params.rights_delay in
    let n_seeded = ref n in
    for cycle_int = 0 to rd - 1 do
      List.iter
        (fun (b_addr, own, staked, wdel) ->
          let frozen = StakingModel.Mutez.(own + staked) in
          n_seeded :=
            StakingModel.net_sel_set
              b_addr
              (StakingModel.Cycle.of_int cycle_int)
              (frozen, wdel)
              !n_seeded)
        pool_data
    done ;
    return !n_seeded
  in
  (* [bake_with_model]: bake one block via [bake_setup], then evolve the
     model in lockstep.  Order mirrors proto's apply pipeline:
       (1) apply the operation's effect to the baker ([model_op]) — proto
           applies the op as part of block apply BEFORE cycle_end fires;
       (2) [inject_block_reward] (per-block proposer reward into pool);
       (3) cycle-crossing bookkeeping: [inject_cycle_end_attesting_rewards]
           then [do_global_tick rho=0] (writes [snap_value] at
           [cycle + RightsDelay] per Fix A) — both reflect the
           POST-op state, mirroring proto's cycle_end-after-apply
           ordering.  Phase 6.6.7 (2026-05-01) ordering fix: previously
           [model_op] was applied AFTER [do_global_tick], causing the
           snap at cycle-crossing op-bearing bakes to capture pre-op
           state and diverge from proto's post-op stake_for_cycle. *)
  let prev_meta : Block.full_metadata option ref = ref None in
  let bake_with_model ?operation ?operations ?model_op blk n =
    let* blk', meta = bake_setup ?operation ?operations blk in
    dump_proto_per_block_credits env blk' meta ;
    let cycle_crossed =
      Cycle.(Block.current_cycle blk' > Block.current_cycle blk)
    in
    let n_after_op = match model_op with Some f -> f n | None -> n in
    let* n_after_reward =
      inject_block_reward ~parent:(Some blk) env n_after_op blk'
    in
    (* Phase 7 (session 41, 2026-05-04): when [cycle_crossed = true], proto's
       [cycle_end] for the just-ending cycle K has already fired during the
       apply of [blk] (= last block of K, since [dawn_of_a_new_cycle] is true
       at [last_of_a_cycle]).  The [Lost_attesting_rewards] / [Lost_dal_
       attesting_rewards] events for that cycle-end are recorded in [blk]'s
       block metadata, captured at the previous [bake_with_model] call.
       [prev_meta] holds that metadata.  We pass it to the inject helpers,
       which scan it to gate per-baker credits. *)
    let cycle_end_meta = if cycle_crossed then !prev_meta else None in
    let* n_after_attesting =
      if cycle_crossed then
        let* n1 =
          inject_cycle_end_attesting_rewards
            ~parent:(Some blk)
            ~cycle_end_meta
            env
            n_after_reward
            blk'
        in
        inject_cycle_end_dal_attesting_rewards
          ~parent:(Some blk)
          ~cycle_end_meta
          env
          n1
          blk'
      else return n_after_reward
    in
    let* n_final =
      if cycle_crossed then
        let {rights_delay; tolerable_inactivity; g; l; w; k; e; _} =
          env.params
        in
        (* Finding 7j alignment (session 50, 2026-05-05): the spec's
           [tick_all_bakers_with_sel] now writes at
           [cycle + 1 + consensus_rights_delay], directly mirroring
           proto's [new_cycle + consensus_rights_delay] convention
           (cycle here has [last_cycle] semantics).  The harness passes
           raw [consensus_rights_delay] — pre-7j it passed [crd + 1] to
           compensate for the spec writing at [cycle + crd].
           Finding 7j enrichment: [l] threaded for snap_value's
           over-delegation cap [F * L]. *)
        let consensus_rights_delay =
          env.test_constants.consensus_rights_delay
        in
        let n_after_tick =
          match
            StakingModel.do_global_tick
              rights_delay
              tolerable_inactivity
              g
              l
              w
              k
              e
              consensus_rights_delay
              StakingModel.Mutez.zero
              n_after_attesting
          with
          | Some n' -> n'
          | None ->
              QCheck2.Test.fail_reportf
                "build: do_global_tick rho=0 returned None at cycle boundary"
        in
        (* Finding 7d closure (session 43, 2026-05-04): β
           [override_snap_at_cycle_from_proto] retracted.  The spec's
           [snap_value] now reads [stk_min_delegated_in_cycle] which
           tracks proto's [Full_staking_balance_repr.min_delegated_in_cycle]
           via the cycle-end reset in [tick_baker_cycle_end] and the
           [delta / W] decrement in [do_stake]. *)
        let _ = blk in
        let _ = consensus_rights_delay in
        return n_after_tick
      else return n_after_attesting
    in
    prev_meta := Some meta ;
    return (blk', n_final)
  in
  (* 2. Fund stakers — proto-side: baker transfers [staker_fund] mutez to
     each staker.  Baker's spendable shrinks → proto's RAW
     [Full_staking_balance_repr.delegated] for the baker shrinks by
     [staker_fund] per fund op (the full transfer amount, not divided
     by W).  Option B (2026-05-04): spec's [stk_delegated] is now RAW,
     so the per-op decrement is [staker_fund] directly; W-divide is
     deferred to [snap_value] read time.  Also update
     [stk_min_delegated_in_cycle] via [Z.min] of prev min and new raw
     delegated, mirroring proto's per-op min update. *)
  let* blk, n =
    List.fold_left_es
      (fun (blk, n) s ->
        let* op =
          Op.transaction
            (B blk)
            ~fee:Tez.zero
            baker
            s
            (Tez.of_mutez_exn (Int64.of_int staker_fund))
        in
        let model_op n =
          let pool = StakingModel.net_lookup baker_addr n in
          let new_deleg =
            StakingModel.Mutez.(
              pool.stk_delegated - StakingModel.Mutez.of_int staker_fund)
          in
          let new_min =
            if StakingModel.Mutez.(new_deleg < pool.stk_min_delegated_in_cycle)
            then new_deleg
            else pool.stk_min_delegated_in_cycle
          in
          let pool' =
            {
              pool with
              StakingModel.stk_delegated = new_deleg;
              stk_min_delegated_in_cycle = new_min;
            }
          in
          StakingModel.net_update baker_addr pool' n
        in
        bake_with_model ~operation:op ~model_op blk n)
      (blk, n_genesis)
      stakers
  in
  List.iter Account.add_account stakers_acct ;
  (* 2b. Reveal stakers. *)
  let* blk, n =
    List.fold_left_es
      (fun (blk, n) (a : Account.t) ->
        let* op = Op.revelation ~fee:Tez.zero (B blk) a.pk in
        bake_with_model ~operation:op blk n)
      (blk, n)
      stakers_acct
  in
  (* 3. Baker sets delegate parameters: staking cap and reward edge.

     Session 58 (2026-05-06, S15/S18 unblock): both fields are now
     governed by separate params record entries
     ([delegate_staking_cap], [delegate_edge_billionths]) rather than
     reusing spec's [l] and a hardcoded zero edge.  See
     [params_of_constants] for default mapping (preserves legacy
     behavior). *)
  let delegate_params =
    Adaptive_issuance_helpers.
      {
        limit_of_staking_over_baking = Q.of_int params.delegate_staking_cap;
        edge_of_baking_over_staking =
          Q.div
            (Q.of_int params.delegate_edge_billionths)
            (Q.of_int 1_000_000_000);
      }
  in
  let* set_params_op =
    Adaptive_issuance_helpers.set_delegate_parameters
      (B blk)
      baker
      ~parameters:delegate_params
  in
  let* blk, n = bake_with_model ~operation:set_params_op blk n in
  (* 4. Wait for parameter activation — bake one block at a time so the
     model evolves per-block. *)
  let* blk, n =
    let target_cycles =
      test_constants.delegate_parameters_activation_delay + 1
    in
    let rec loop cycles_left blk_acc n_acc =
      if cycles_left <= 0 then return (blk_acc, n_acc)
      else
        let cycle_pre = Block.current_cycle blk_acc in
        let* blk_next, n_next = bake_with_model blk_acc n_acc in
        if Cycle.(Block.current_cycle blk_next > cycle_pre) then
          loop (cycles_left - 1) blk_next n_next
        else loop cycles_left blk_next n_next
    in
    loop target_cycles blk n
  in
  (* 5. Staker delegates to baker — model: do_set_delegate_net.

     Finding 7k (session 52, 2026-05-05): apply harness compensation
     mirroring proto's [add_delegated_stake] for the new delegate.
     Spec's [do_set_delegate] only updates [stk_delegated_set]; the
     [stk_delegated] bump is the harness's responsibility until the
     delegation/token composition lands.  See
     [bump_delegated_for_set_delegate] above and [STATUS.md §"Trust
     root" Finding 7k]. *)
  let* staker_bal_pre_op = Context.Contract.balance (B blk) staker in
  let staker_bal_pre_op_mutez =
    StakingModel.Mutez.of_int (Tez.to_mutez staker_bal_pre_op |> Int64.to_int)
  in
  let* set_del_op =
    Op.delegation ~force_reveal:true (B blk) staker (Some baker_pkh)
  in
  let* blk, n =
    let model_op n =
      match StakingModel.do_set_delegate_net baker_addr staker_addr n with
      | Some n' -> bump_delegated_for_set_delegate 0 staker_bal_pre_op_mutez n'
      | None ->
          QCheck2.Test.fail_reportf "build: do_set_delegate_net returned None"
    in
    bake_with_model ~operation:set_del_op ~model_op blk n
  in
  (* 6. Baker self-stakes — model: do_stake_net (caller=delegate). *)
  let* stake_baker_op =
    Op.transaction
      (B blk)
      ~entrypoint:Entrypoint.stake
      ~fee:Tez.zero
      baker
      baker
      (Tez.of_mutez_exn (Int64.of_int specs.baker_self_stake))
  in
  let* blk, n =
    let model_op n =
      match
        StakingModel.do_stake_net
          params.k
          baker_addr
          baker_addr
          (StakingModel.Mutez.of_int specs.baker_self_stake)
          n
      with
      | Some n' -> n'
      | None ->
          QCheck2.Test.fail_reportf "build: do_stake_net (self) returned None"
    in
    bake_with_model ~operation:stake_baker_op ~model_op blk n
  in
  (* 7. Staker externally stakes — model: do_stake_net (caller≠delegate). *)
  let* stake_staker_op =
    Op.transaction
      (B blk)
      ~entrypoint:Entrypoint.stake
      ~fee:Tez.zero
      staker
      staker
      (Tez.of_mutez_exn (Int64.of_int specs.staker_amount))
  in
  let* blk, n =
    let model_op n =
      match
        StakingModel.do_stake_net
          params.k
          baker_addr
          staker_addr
          (StakingModel.Mutez.of_int specs.staker_amount)
          n
      with
      | Some n' -> n'
      | None ->
          QCheck2.Test.fail_reportf
            "build: do_stake_net (external) returned None"
    in
    bake_with_model ~operation:stake_staker_op ~model_op blk n
  in
  let _ = staker in
  (* silence unused warning — legacy binding kept for readability above *)
  (* Phase 6.6.7 (2026-05-01): the project-from-proto-at-end seed plus
     [do_global_tick rho=0] advance has been replaced by per-block
     reward replay through [bake_with_model] (above).  The model is
     in lockstep with proto by the time we reach here.  Final
     [check_projection] verifies the lockstep before scenarios start. *)
  let* () = ValidationMachine.check_projection blk env n in
  return (blk, n, env)
