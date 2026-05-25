(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Finding F-48 — bonus-addend computation deferred (lens-1
    second-pass top-5).

    Closure: added [compute_bonus] to `theories/AdaptiveIssuance.v`
    as a PURE FORMULA mirroring proto's
    `adaptive_issuance_storage.ml::compute_bonus` (lines 202-245).
    Path-2 simplification: spec does NOT track [previous_bonus] as
    state — caller threads it (e.g.\ harness reads proto's stored
    [Issuance_bonus[before_for_cycle]] and passes through).  Full
    state-machine dynamics (per-cycle Issuance_bonus storage
    updates) are deferred; the harness today does not exercise
    stake_ratio dead-zone crossings (test scenarios keep
    stake_ratio ≪ 48 %).

    Three cases:

    - **Dead-zone bypass — bonus unchanged**: when stake_ratio is
      within [center_dz - radius_dz, center_dz + radius_dz], the
      unsigned distance is 0, q_dist is 0, so [new_bonus =
      previous_bonus] (clamped to [[0, max_new_bonus]]).  Pins the
      "stake_ratio in target → no bonus change" property.

    - **Below dead-zone — bonus grows**: stake_ratio < center_dz -
      radius_dz triggers positive q_dist; [new_bonus > previous_bonus]
      (modulo upper-cap).  Mirrors proto's "push reward up when
      stake under-deployed".

    - **Above dead-zone — bonus shrinks**: stake_ratio > center_dz
      + radius_dz triggers negative q_dist; [new_bonus <
      previous_bonus] (modulo lower-cap to 0).  Mirrors proto's
      "pull reward down when stake over-deployed".

    Status: GREEN expected.  On RED: re-open F-48 (likely the
    [compute_bonus] formula drifted from proto). *)

let q_of_pct n = Q.(of_int n / of_int 100)

let q_zero = Q.zero

let q_one = Q.one

let q_of_int = Q.of_int

(* Default reward_params under proto's mainnet (rough values):
   center_dz = 50%, radius_dz = 2%, max_bonus = 5%, growth_rate = 0.01. *)
let center_dz = q_of_pct 50

let radius_dz = q_of_pct 2

let max_bonus = q_of_pct 5

let growth_rate = Q.(of_int 1 / of_int 100)

let issuance_ratio_max = q_of_pct 10

let base_reward_coeff_ratio = q_of_pct 5 (* arbitrary; gives base_dist_to_max = 5% *)

let seconds_per_cycle = 24 * 60 * 60 (* 1 day = 86_400 s; q_days_per_cycle = 1 *)

(* -------------------------------------------------------------------------- *)
(*  Dead-zone bypass: stake_ratio in [48%, 52%] → bonus unchanged             *)
(* -------------------------------------------------------------------------- *)

let tc_dead_zone_bypass () =
  let previous_bonus = q_of_pct 1 (* arbitrary, in [0, max_bonus] *) in
  (* Test at center, lower edge, upper edge of dead-zone *)
  List.iter
    (fun stake_ratio_pct ->
      let stake_ratio = q_of_pct stake_ratio_pct in
      let new_bonus =
        AdaptiveIssuance.compute_bonus
          ~issuance_ratio_max
          ~seconds_per_cycle
          ~stake_ratio
          ~base_reward_coeff_ratio
          ~previous_bonus
          ~max_bonus
          ~growth_rate
          ~center_dz
          ~radius_dz
      in
      Alcotest.(check bool)
        (Format.asprintf
           "dead-zone (stake_ratio = %d%%): new_bonus = previous_bonus"
           stake_ratio_pct)
        true
        (Q.equal new_bonus previous_bonus))
    [48; 49; 50; 51; 52]

(* -------------------------------------------------------------------------- *)
(*  Below dead-zone: stake_ratio < 48% → bonus grows                          *)
(* -------------------------------------------------------------------------- *)

let tc_below_dead_zone_grows () =
  let previous_bonus = q_of_pct 1 in
  let stake_ratio = q_of_pct 30 in (* well below dead-zone *)
  let new_bonus =
    AdaptiveIssuance.compute_bonus
      ~issuance_ratio_max
      ~seconds_per_cycle
      ~stake_ratio
      ~base_reward_coeff_ratio
      ~previous_bonus
      ~max_bonus
      ~growth_rate
      ~center_dz
      ~radius_dz
  in
  Alcotest.(check bool)
    "below dead-zone (stake_ratio = 30%): new_bonus > previous_bonus"
    true
    (Q.gt new_bonus previous_bonus)

(* -------------------------------------------------------------------------- *)
(*  Above dead-zone: stake_ratio > 52% → bonus shrinks                        *)
(* -------------------------------------------------------------------------- *)

let tc_above_dead_zone_shrinks () =
  let previous_bonus = q_of_pct 1 in
  let stake_ratio = q_of_pct 70 in (* well above dead-zone *)
  let new_bonus =
    AdaptiveIssuance.compute_bonus
      ~issuance_ratio_max
      ~seconds_per_cycle
      ~stake_ratio
      ~base_reward_coeff_ratio
      ~previous_bonus
      ~max_bonus
      ~growth_rate
      ~center_dz
      ~radius_dz
  in
  Alcotest.(check bool)
    "above dead-zone (stake_ratio = 70%): new_bonus < previous_bonus"
    true
    (Q.lt new_bonus previous_bonus)

(* -------------------------------------------------------------------------- *)
(*  Lower-cap: bonus clamped to ≥ 0                                           *)
(* -------------------------------------------------------------------------- *)

let tc_lower_cap_at_zero () =
  let previous_bonus = q_zero in (* already at 0 *)
  let stake_ratio = q_of_pct 99 in (* extreme above dead-zone *)
  let new_bonus =
    AdaptiveIssuance.compute_bonus
      ~issuance_ratio_max
      ~seconds_per_cycle
      ~stake_ratio
      ~base_reward_coeff_ratio
      ~previous_bonus
      ~max_bonus
      ~growth_rate
      ~center_dz
      ~radius_dz
  in
  Alcotest.(check bool)
    "lower-cap: new_bonus = 0 even when shrinking from already-zero \
     (Qmax with 0)"
    true
    (Q.equal new_bonus q_zero)

let _ = q_one
let _ = q_of_int

let () =
  Alcotest.run
    "staking-regressions-f48"
    [
      ( "f48_bonus_addend",
        [
          Alcotest.test_case
            "dead-zone bypass: bonus unchanged at stake_ratio ∈ [48%, 52%]"
            `Quick
            tc_dead_zone_bypass;
          Alcotest.test_case
            "below dead-zone (30%): bonus grows"
            `Quick
            tc_below_dead_zone_grows;
          Alcotest.test_case
            "above dead-zone (70%): bonus shrinks"
            `Quick
            tc_above_dead_zone_shrinks;
          Alcotest.test_case
            "lower-cap at zero: shrinking from 0 stays at 0"
            `Quick
            tc_lower_cap_at_zero;
        ] );
    ]
