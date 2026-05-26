(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Thin OCaml facade over the Zarith-extracted [SwrrModelZ].

    The Rocq spec is extracted to Zarith ([Big_int_Z.big_int], aka [Z.t])
    so credit arithmetic never overflows 63-bit OCaml int.  This facade
    closes the section variables [R] and [order] once per cycle so the
    conformance harness only passes the variable arguments.  Phantom
    types are intentionally NOT used at Phase 5: SWRR has no
    unit-confusion risk like staking's mutez-vs-shares slip, so we
    optimise for harness ergonomics. *)

module M = SwrrModelZ

(* -------------------------------------------------------------------------
   Re-exports
   ------------------------------------------------------------------------- *)

type delegate = M.delegate
type delegate_state = M.delegate_state = {
  d_id : delegate;
  d_stake : Z.t;
  d_credit : Z.t;
}
type state = delegate_state list
type selected = delegate list

let mk_delegate_state ~id ~stake ~credit : delegate_state =
  { d_id = id; d_stake = stake; d_credit = credit }

let total_stake : state -> Z.t = M.total_stake
let credit_increment : state -> state = M.credit_increment
let cycle_transition : state -> delegate list -> (delegate * Z.t) list -> state =
  M.cycle_transition
let deactivation_reset : state -> delegate list -> state = M.deactivation_reset

(* -------------------------------------------------------------------------
   Cycle-pinned API
   ------------------------------------------------------------------------- *)

(** A [config] bundles the per-cycle constants the spec parameterises over:
    [r] is the cycle length in blocks (= [Constants_storage.blocks_per_cycle]
    on the live protocol), and [order] realises the abstract ≺_𝒟 tie-break
    relation.  The harness instantiates this oracle from the
    ValidationMachine per AGENT_PREAMBLE §"Tie-break discipline". *)
type config = {
  r : Z.t;
  order : delegate -> delegate -> bool;
}

(** [tick cfg st] runs ONE precompute step: credit increment, winner pick
    under [cfg.order], winner's credit decreased by [S0].  Returns
    [(winner, st')] or [None] when [st = []].  Exposed for TC_F02b-style
    intra-cycle instrumentation; [precompute_cycle] is the cycle-level
    composition of [R] [tick]s. *)
let tick (cfg : config) (st : state) : (delegate * state) option =
  M.tick cfg.order st

(** [precompute_cycle cfg st] runs the round-0 precomputation for one
    cycle.  Returns the [(Selected, final_credits)] pair: the
    cycle-length list of round-0 bakers, plus the post-cycle credit
    vector to feed into the next cycle's [cycle_transition]. *)
let precompute_cycle (cfg : config) (st : state) : selected * state =
  M.precompute_cycle cfg.r cfg.order st

(** [selected_of cfg st] is the first projection of [precompute_cycle]. *)
let selected_of (cfg : config) (st : state) : selected =
  M.selected_of cfg.r cfg.order st

(** [final_credits_of cfg st] is the second projection of
    [precompute_cycle]. *)
let final_credits_of (cfg : config) (st : state) : state =
  M.final_credits_of cfg.r cfg.order st

(** [baker_at cfg selected ~level ~round_] mirrors LaTeX Def 3.4:
    [baker(level, round) = Selected((level + 3·round) mod R)]. *)
let baker_at (cfg : config) (selected : selected) ~(level : Z.t)
    ~(round_ : Z.t) : delegate option =
  M.baker_at cfg.r selected level round_

(* -------------------------------------------------------------------------
   Convenience helpers (Phase 5 — minimal; harness extends as needed)
   ------------------------------------------------------------------------- *)

(** Build a config with the lexicographic-int tie-break (commonly used
    in tests). *)
let default_int_order : delegate -> delegate -> bool = ( < )

let make_config ?(order = default_int_order) ~r () : config = { r; order }
