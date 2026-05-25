(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Hand-written OCaml equivalent of [theories/OpCmpTypes.v].

    The extracted [OpCmpFunction.ml] does [open OpCmpTypes] to bring these
    types and helper functions into scope.  This module must stay in sync with
    the Rocq source; it is NOT auto-generated.

    Constructor argument layout mirrors Rocq extraction conventions:
    multi-argument constructors become tuple arguments so that
    [W_attestation (ri, slot, dal)] compiles as a standard OCaml pattern. *)

(* ── 1. Validation pass ─────────────────────────────────────────────────── *)

type pass = Consensus | Voting | Anonymous | Manager | Noop

let pass_rank = function
  | Consensus -> 4
  | Voting    -> 3
  | Anonymous -> 2
  | Manager   -> 1
  | Noop      -> 0

(* ── 2. Round-infos ──────────────────────────────────────────────────────── *)

type round_infos = {ri_level : int; ri_round : int}

(* ── 3. Flat weight type ─────────────────────────────────────────────────── *)

type weight =
  (* Consensus pass *)
  | W_attestation of round_infos * int * int
  | W_preattestation of round_infos * int
  | W_aggregate of round_infos * int list
  (* Voting pass *)
  | W_proposals of int * int list
  | W_ballot of int * int list
  (* Anonymous pass — listed in decreasing priority tier *)
  | W_double_consensus of round_infos
  | W_double_baking of round_infos * int list
  | W_dal_entrapment of int * int
  | W_vdf of int list
  | W_seed_nonce of int
  | W_activate of int list
  | W_drain_delegate of int list
  (* Manager pass *)
  | W_manager of int * int * int list
  (* Noop pass *)
  | W_noop

(* ── 4. Operation weight ─────────────────────────────────────────────────── *)

type operation_weight = {ow_pass : pass; ow_weight : weight}

(* ── 5. Sub-pass tier and round-extraction functions ─────────────────────── *)

let consensus_tier = function
  | W_aggregate _      -> 2
  | W_attestation _    -> 1
  | W_preattestation _ -> 0
  | _                  -> -1

let anon_tier = function
  | W_double_consensus _ -> 6
  | W_double_baking _    -> 5
  | W_dal_entrapment _   -> 4
  | W_vdf _              -> 3
  | W_seed_nonce _       -> 2
  | W_activate _         -> 1
  | W_drain_delegate _   -> 0
  | _                    -> -1

let vote_tier = function
  | W_proposals _ -> 1
  | W_ballot _    -> 0
  | _             -> -1

let consensus_round = function
  | W_attestation (ri, _, _)  -> ri
  | W_preattestation (ri, _)  -> ri
  | W_aggregate (ri, _)       -> ri
  | _                         -> {ri_level = 0; ri_round = 0}
