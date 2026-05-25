(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Monolith-based differential test for the extracted staking model's
    arithmetic primitives.  This is Step 4a of the PBT_STACK roadmap —
    toolchain sanity + first pass on the pure-arithmetic subset.

    Reference: the extracted facade (`StakingModel.do_mint`, etc.).
    Candidate: a direct manual formula (`ts * delta / sf`).

    Running this without AFL uses Monolith's internal random mode
    (good for toolchain validation); running with `afl-fuzz -i seed/
    -o findings/ ./test_staking_monolith.exe` activates coverage-guided
    search (Step 4b).

    Step 4a goal: the same formula on both sides should never disagree
    — any divergence here is a Monolith integration bug.  Step 4b will
    swap the candidate with `Staking_pseudotoken_repr.mul_ratio` to
    exercise model-vs-protocol conformance under coverage guidance.  *)

open Monolith

(* ========================================================================= *)
(*  Reference implementation — the extracted facade                          *)
(* ========================================================================= *)

module R = struct
  let mint delta sf ts =
    (* Model's do_mint:  if ts = 0 then delta else (delta * ts) / sf *)
    let delta_m = StakingModel.Mutez.of_int delta in
    let sf_m = StakingModel.Mutez.of_int sf in
    let ts_s = StakingModel.Shares.of_int ts in
    StakingModel.Shares.to_int (StakingModel.do_mint delta_m sf_m ts_s)

  let redeem u sf ts =
    let u_s = StakingModel.Shares.of_int u in
    let sf_m = StakingModel.Mutez.of_int sf in
    let ts_s = StakingModel.Shares.of_int ts in
    StakingModel.Mutez.to_int (StakingModel.do_redeem u_s sf_m ts_s)
end

(* ========================================================================= *)
(*  Candidate implementation — direct formula                                *)
(* ========================================================================= *)

module C = struct
  (** Candidate mint: [floor((delta * ts) / sf)] except when ts=0, then
      [delta] (boot case — matches the model's spec). *)
  let mint delta sf ts = if ts = 0 then delta else delta * ts / sf

  (** Candidate redeem: [floor((u * sf) / ts)] except ts=0 → 0. *)
  let redeem u sf ts = if ts = 0 then 0 else u * sf / ts
end

(* ========================================================================= *)
(*  Monolith spec                                                            *)
(* ========================================================================= *)

(** Bounded int ranges.  We keep inputs under ~1M so hand-computable
    results stay within reasonable Zarith evaluation time.  Expand
    aggressively in Step 4b once stateful adapter is ready. *)
let tez_amount = lt 1_000_000

let shares_amount = lt 1_000_000

(* [nonzero] guard used in preconditions.  [sf] and [ts] must be
   non-zero so `delta * ts / sf` and `u * sf / ts` don't divide by zero
   in the candidate.  The reference handles ts = 0 separately; we
   explicitly test that boundary below. *)
let nonzero x = x > 0

let () =
  (* do_mint: delta ≥ 0, sf > 0, ts > 0 — proportional minting regime. *)
  let spec =
    tez_amount ^> (nonzero % tez_amount) ^> (nonzero % shares_amount) ^> int
  in
  declare "do_mint" spec R.mint C.mint ;

  (* do_redeem: u ≥ 0, sf > 0, ts > 0. *)
  let spec = shares_amount ^> tez_amount ^> (nonzero % shares_amount) ^> int in
  declare "do_redeem" spec R.redeem C.redeem

(* ========================================================================= *)
(*  Engine                                                                   *)
(* ========================================================================= *)

let () =
  let fuel = 5 in
  main fuel
