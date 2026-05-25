(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Thin int-facing facade over [AdaptiveIssuanceZ] (auto-extracted from
    [theories/AdaptiveIssuance.v]).

    Phase 6.6.3.c+iii (2026-04-27): the hand-written Zarith.Q port that
    previously lived here has been replaced.  All AI computations are now
    produced by [Rocq Extraction] from the Rocq spec; this file only
    rewraps the positional+[Big_int_Z.big_int]-cycled interface as the
    labelled-arg+[int]-cycled interface that the harness expects. *)

let big_of_int = Big_int_Z.big_int_of_int

(** Mirrors the Rocq record exactly, but with OCaml [int] cycle indices
    so the harness can build it from a [Constants.Parametric.t] without
    [Big_int_Z] conversions at every call site. *)
type adaptive_rewards_params = {
  ai_initial_period : int;
  ai_transition_period : int;
  ai_issuance_ratio_initial_min : Q.t;
  ai_issuance_ratio_initial_max : Q.t;
  ai_issuance_ratio_final_min : Q.t;
  ai_issuance_ratio_final_max : Q.t;
}

let to_z (p : adaptive_rewards_params) :
    AdaptiveIssuanceZ.adaptive_rewards_params =
  {
    AdaptiveIssuanceZ.ai_initial_period = big_of_int p.ai_initial_period;
    ai_transition_period = big_of_int p.ai_transition_period;
    ai_issuance_ratio_initial_min = p.ai_issuance_ratio_initial_min;
    ai_issuance_ratio_initial_max = p.ai_issuance_ratio_initial_max;
    ai_issuance_ratio_final_min = p.ai_issuance_ratio_final_min;
    ai_issuance_ratio_final_max = p.ai_issuance_ratio_final_max;
  }

let truncate_reward_coeff ~(issuance_ratio_min : Q.t)
    ~(issuance_ratio_max : Q.t) (f : Q.t) : Q.t =
  AdaptiveIssuanceZ.truncate_reward_coeff
    f
    issuance_ratio_min
    issuance_ratio_max

let compute_extremum ~(launch_cycle_opt : int option) ~(new_cycle : int)
    ~(initial_period : int) ~(transition_period_in : int) ~(initial : Q.t)
    ~(final : Q.t) : Q.t =
  AdaptiveIssuanceZ.compute_extremum
    (Option.map big_of_int launch_cycle_opt)
    (big_of_int new_cycle)
    (big_of_int initial_period)
    (big_of_int transition_period_in)
    initial
    final

let compute_min ~(params : adaptive_rewards_params)
    ~(launch_cycle_opt : int option) ~(new_cycle : int) : Q.t =
  AdaptiveIssuanceZ.compute_min
    (to_z params)
    (Option.map big_of_int launch_cycle_opt)
    (big_of_int new_cycle)

let dyn_max (stake_ratio : Q.t) : Q.t = AdaptiveIssuanceZ.dyn_max stake_ratio

let compute_max ~(params : adaptive_rewards_params)
    ~(launch_cycle_opt : int option) ~(new_cycle : int) ~(stake_ratio : Q.t)
    ~(issuance_ratio_min : Q.t) : Q.t =
  AdaptiveIssuanceZ.compute_max
    (to_z params)
    (Option.map big_of_int launch_cycle_opt)
    (big_of_int new_cycle)
    stake_ratio
    issuance_ratio_min

let compute_reward_coeff_ratio_without_bonus ~(stake_ratio : Q.t)
    ~(issuance_ratio_min : Q.t) ~(issuance_ratio_max : Q.t) : Q.t =
  AdaptiveIssuanceZ.compute_reward_coeff_ratio_without_bonus
    stake_ratio
    issuance_ratio_min
    issuance_ratio_max

let ai_coefficient_static ~(params : adaptive_rewards_params)
    ~(launch_cycle_opt : int option) ~(new_cycle : int) ~(stake_ratio : Q.t) :
    Q.t =
  AdaptiveIssuanceZ.ai_coefficient_static
    (to_z params)
    (Option.map big_of_int launch_cycle_opt)
    (big_of_int new_cycle)
    stake_ratio

let compute_coeff ~(issuance_ratio_min : Q.t) ~(issuance_ratio_max : Q.t)
    ~(base_total_issued_per_minute : Q.t) ~(base_reward_coeff_ratio : Q.t)
    ~(q_total_supply : Q.t) ~(bonus : Q.t) : Q.t =
  AdaptiveIssuanceZ.compute_coeff
    issuance_ratio_min
    issuance_ratio_max
    base_total_issued_per_minute
    base_reward_coeff_ratio
    q_total_supply
    bonus

let ai_coefficient_full ~(params : adaptive_rewards_params)
    ~(launch_cycle_opt : int option) ~(new_cycle : int) ~(stake_ratio : Q.t)
    ~(base_total_issued_per_minute : Q.t) ~(q_total_supply : Q.t) ~(bonus : Q.t)
    : Q.t =
  AdaptiveIssuanceZ.ai_coefficient_full
    (to_z params)
    (Option.map big_of_int launch_cycle_opt)
    (big_of_int new_cycle)
    stake_ratio
    base_total_issued_per_minute
    q_total_supply
    bonus

(** F-48 closure (lens-1 second-pass top-5, 2026-05-08): pure-formula
    bonus computation.  Direct facade over auto-extracted
    [AdaptiveIssuanceZ.compute_bonus].  Caller threads
    [previous_bonus] (e.g.\ harness reads proto's stored
    [Issuance_bonus[before_for_cycle]] and passes through).  Spec
    does not track bonus state — Path-2 simplification. *)
let compute_bonus ~(issuance_ratio_max : Q.t) ~(seconds_per_cycle : int)
    ~(stake_ratio : Q.t) ~(base_reward_coeff_ratio : Q.t)
    ~(previous_bonus : Q.t) ~(max_bonus : Q.t) ~(growth_rate : Q.t)
    ~(center_dz : Q.t) ~(radius_dz : Q.t) : Q.t =
  AdaptiveIssuanceZ.compute_bonus
    issuance_ratio_max
    (big_of_int seconds_per_cycle)
    stake_ratio
    base_reward_coeff_ratio
    previous_bonus
    max_bonus
    growth_rate
    center_dz
    radius_dz
