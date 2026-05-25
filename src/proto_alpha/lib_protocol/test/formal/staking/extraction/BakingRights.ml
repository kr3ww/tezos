(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Thin int-facing facade over [StakingModelZ]'s baking-rights symbols
    (auto-extracted from [theories/BakingRights.v]).

    Phase 6.6.4+iii (2026-04-27): the hand-written line-by-line port that
    previously lived here has been replaced.  All baking-rights
    computations are now produced by [Rocq Extraction] from the Rocq
    spec; this file only rewraps the [Big_int_Z]-based interface as the
    [int]-based one the harness/regressions expect.

    Sharing types with [StakingModelZ] (via the same [Extraction] block
    rather than a separate one) avoids the [staking_state] type-clash a
    standalone [BakingRightsZ] module would create. *)

let big = Big_int_Z.big_int_of_int

let to_int (b : Big_int_Z.big_int) : int =
  if Big_int_Z.is_int_big_int b then Big_int_Z.int_of_big_int b
  else failwith "BakingRights: big_int out of int range"

let baker_total_frozen (sigma : StakingModel.staking_state) : int =
  to_int (StakingModelZ.baker_total_frozen (StakingModel.state_in sigma))

(** Mirrors proto's [Stake_repr.staking_weight = frozen +
    weighted_delegated].  Added 2026-04-27 after the [stk_delegated]
    lift retracted the "weighted_delegated = 0 simplification". *)
let baker_staking_weight (sigma : StakingModel.staking_state) : int =
  to_int (StakingModelZ.baker_staking_weight (StakingModel.state_in sigma))

let has_minimal_frozen_stake_b (sigma : StakingModel.staking_state)
    ~(minimal_frozen_stake : int) : bool =
  StakingModelZ.has_minimal_frozen_stake_b
    (StakingModel.state_in sigma)
    (big minimal_frozen_stake)

let has_minimal_stake_to_participate_b (sigma : StakingModel.staking_state)
    ~(minimal_stake : int) : bool =
  StakingModelZ.has_minimal_stake_to_participate_b
    (StakingModel.state_in sigma)
    (big minimal_stake)

let eligible_baker (sigma : StakingModel.staking_state)
    ~(minimal_frozen_stake : int) ~(minimal_stake : int) : bool =
  StakingModelZ.eligible_baker
    (StakingModel.state_in sigma)
    (big minimal_frozen_stake)
    (big minimal_stake)

(** [stake_distribution n ~cycle ~minimal_frozen_stake ~minimal_stake]:
    spec's analogue of proto's leader-selection eligible-distribution
    at the rights cycle.  Closure of Finding F-30 (lens-1 top-5,
    2026-05-08): [cycle] is the new mandatory argument; the per-baker
    weight is now resolved from [n.net_selection] at this cycle (=
    proto's [Selected_distribution_for_cycle cycle]) rather than from
    live pool state.  Pass [n.current_cycle |> Cycle.to_int] for
    "rights at the current cycle" (matches [do_reward_net]'s
    snap-read convention). *)
let stake_distribution (n : StakingModel.network_state)
    ~(cycle : int) ~(minimal_frozen_stake : int) ~(minimal_stake : int) :
    (StakingModel.address * int) list =
  let d =
    StakingModelZ.stake_distribution
      (StakingModel.net_state_in n)
      (big cycle)
      (big minimal_frozen_stake)
      (big minimal_stake)
  in
  List.map (fun (a, w) -> (List.map to_int a, to_int w)) d

let total_active_stake (d : (StakingModel.address * int) list) : int =
  List.fold_left (fun acc (_, w) -> acc + w) 0 d

let cumulative_cdf (d : (StakingModel.address * int) list) :
    (StakingModel.address * int) list =
  let dz = List.map (fun (a, w) -> (List.map big a, big w)) d in
  let cdf = StakingModelZ.cumulative_cdf dz in
  List.map (fun (a, w) -> (List.map to_int a, to_int w)) cdf

let baking_rights_sample (d : (StakingModel.address * int) list) (r : int) :
    StakingModel.address option =
  let dz = List.map (fun (a, w) -> (List.map big a, big w)) d in
  match StakingModelZ.baking_rights_sample dz (big r) with
  | None -> None
  | Some a -> Some (List.map to_int a)
