(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** swrr_machine — Symbolic + Validation machine wrapper for SWRR.

    Pattern follows the staking project's test_helpers/staking_machine.ml.
    Two machines run in lockstep:

    - [SymbolicMachine] runs the extracted Rocq model
      ([Swrr_model.precompute_cycle], [Swrr_model.baker_at], etc.)
    - [ValidationMachine] runs the live proto_alpha implementation via
      [Block.bake_until_next_cycle] + [Swrr_sampler.get_baker]

    Each step's outputs are projected via [project] and asserted equal with
    strict integer equality (no tolerance).

    Phase-5 status: the [ValidationMachine] side ships as a compile-only
    skeleton because the dune wiring to [tezos-protocol-alpha.protocol]
    landed at Phase 6.  The [SymbolicMachine] side and [Step] vocabulary
    are complete. *)

module SM = SwrrModel

(* ============================================================= *)
(* Step vocabulary                                                *)
(* ============================================================= *)

(** A scenario is a sequence of [step]s applied to an initial [env].  Each
    constructor maps onto a transition in §3 of [SWRRSpec.tex]. *)
type step =
  | PrecomputeCycle
      (** Run the round-0 precomputation for the current cycle (Def 3.3). *)
  | BakerAt of {level : Z.t; round_ : Z.t}
      (** Look up the baker at (level, round) via Def 3.4. *)
  | CycleTransition of {
      delegates_next : SM.delegate list;
      stakes_next : (SM.delegate * Z.t) list;
    }
      (** Move to the next cycle's initial state per Def 3.5. *)
  | Deactivate of SM.delegate list
      (** Reset credits per Def 3.6. *)

(* ============================================================= *)
(* Environment                                                    *)
(* ============================================================= *)

type env = {
  r : Z.t;
      (** Blocks per cycle.  Pinned at scenario start; in proto =
          [Constants_storage.blocks_per_cycle]. *)
  order : SM.delegate -> SM.delegate -> bool;
      (** Tie-break oracle.  In the conformance harness this is reseeded
          from the [ValidationMachine]'s observed selected-baker on each
          tie; see AGENT_PREAMBLE §"Tie-break discipline". *)
  initial_delegates : SM.delegate list;
  initial_stakes : (SM.delegate * Z.t) list;
}

let default_env : env =
  {
    r = Z.of_int 10800;
    order = SM.default_int_order;
    initial_delegates = [];
    initial_stakes = [];
  }

let cfg_of_env (e : env) : SM.config = SM.make_config ~order:e.order ~r:e.r ()

(* ============================================================= *)
(* SymbolicMachine — runs the extracted Rocq model                *)
(* ============================================================= *)

module SymbolicMachine = struct
  type t = {
    cfg : SM.config;
    state : SM.state;
    last_selected : SM.selected option;
  }

  let initial (env : env) : t =
    let st =
      List.map
        (fun d ->
          let stake =
            try List.assoc d env.initial_stakes
            with Not_found -> Z.zero
          in
          SM.mk_delegate_state ~id:d ~stake ~credit:Z.zero)
        env.initial_delegates
    in
    {cfg = cfg_of_env env; state = st; last_selected = None}

  let apply (s : t) (step : step) : t =
    match step with
    | PrecomputeCycle ->
        let selected, final_credits = SM.precompute_cycle s.cfg s.state in
        {s with state = final_credits; last_selected = Some selected}
    | BakerAt _ ->
        (* Pure query — no state mutation. *)
        s
    | CycleTransition {delegates_next; stakes_next} ->
        let st' = SM.cycle_transition s.state delegates_next stakes_next in
        {s with state = st'; last_selected = None}
    | Deactivate ids ->
        let st' = SM.deactivation_reset s.state ids in
        {s with state = st'}

  let project (s : t) (step : step) =
    (* Projection per step kind.  Returns a polymorphic value that the
       harness compares against the ValidationMachine's projection.  The
       projection shape for each step is documented inline. *)
    match step with
    | PrecomputeCycle ->
        (* (Selected as list, final credits as id->Z assoc) *)
        let credits =
          List.map
            (fun (d : SM.delegate_state) -> (d.d_id, d.d_credit))
            s.state
        in
        `Precompute (s.last_selected, credits)
    | BakerAt {level; round_} ->
        let baker =
          match s.last_selected with
          | None -> None
          | Some sel -> SM.baker_at s.cfg sel ~level ~round_
        in
        `Baker baker
    | CycleTransition _ ->
        let credits =
          List.map
            (fun (d : SM.delegate_state) -> (d.d_id, d.d_credit))
            s.state
        in
        `Transition credits
    | Deactivate _ ->
        let credits =
          List.map
            (fun (d : SM.delegate_state) -> (d.d_id, d.d_credit))
            s.state
        in
        `Deactivate credits
end

(* ============================================================= *)
(* ValidationMachine — runs the live proto_alpha                  *)
(* ============================================================= *)

(* Phase 5: skeleton only.  At Phase 6 this module is filled in with:
   - [Block.t] state with [swrr_new_baker_lottery_enable] = true
   - [Block.bake_until_next_cycle] driver
   - [Swrr_sampler.get_baker] queries
   - [Storage.Stake.Selected_bakers.find] read-back to project the
     per-cycle Selected sequence
   The skeleton compiles standalone so the test/ dune can link it. *)

module ValidationMachine = struct
  type t = {
    env : env;
    (* TODO Phase 6: [block : Block.t]. *)
  }

  let initial (env : env) : t = {env}

  let apply (s : t) (_step : step) : t =
    (* TODO Phase 6: drive the proto via Block.bake. *)
    s

  let project (_s : t) (_step : step) =
    (* TODO Phase 6: extract Selected_bakers FallbackArray + credits
       from storage.  Stub at Phase 5 so the harness types compile. *)
    `Stub
end

(* ============================================================= *)
(* Conformance assertion                                          *)
(* ============================================================= *)

(** Asserts that [SymbolicMachine.project sym step] equals
    [ValidationMachine.project val_ step] using strict integer equality on
    all projection fields.  Wired up at Phase 6 once the ValidationMachine
    is live. *)
let assert_conformance (_sym : SymbolicMachine.t)
    (_val_ : ValidationMachine.t) (_step : step) : unit =
  (* TODO Phase 6: per-field assertions with Alcotest.
     Coverage probe is invoked here as well. *)
  ()
