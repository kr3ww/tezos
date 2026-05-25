(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Coverage probe — Hashtbl-backed equivalence-class instrument.

    Records the 7-dim tuple defined in [COVERAGE_INSTRUCTIONS.md]:

      (delegate_count, round, stake_distribution_shape, prior_credit_bucket,
       selection_event, tie_present, cycle_offset)

    Eq-class count over time tracks domain saturation; plateau across three
    long-duration runs at ±2% is the lock-eligibility criterion (apparatus
    [docs/coverage.md]). *)

(* ============================================================= *)
(* Project-specific eq-class tuple                                *)
(* ============================================================= *)

type delegate_count_bucket =
  | DC_1
  | DC_2
  | DC_3_to_5
  | DC_6_to_10
  | DC_11_to_50
  | DC_51_plus

type round_bucket =
  | R_0
  | R_1
  | R_2
  | R_3_to_9
  | R_10_to_99
  | R_100_plus

type stake_shape =
  | Uniform
  | Bimodal
  | PowerLaw
  | SingleDominant
  | NearEqual

type credit_bucket =
  | C_all_zero
  | C_mixed_signs
  | C_near_neg_S
  | C_near_pos_S
  | C_at_lemma_3_1_boundary

type selection_event =
  | Round_0_lookup
  | Round_r_lookup
  | Precompute_full_cycle
  | Cycle_transition_event

type tie_kind =
  | Tie_none
  | Tie_pair
  | Tie_triple_or_more

type cycle_offset =
  | First_cycle
  | Mid_cycle_run
  | Post_deactivation
  | Post_new_delegate

type probe_tuple = {
  delegate_count : delegate_count_bucket;
  round : round_bucket;
  stake : stake_shape;
  credit : credit_bucket;
  event : selection_event;
  tie : tie_kind;
  offset : cycle_offset;
}

(* ============================================================= *)
(* Bucketing helpers                                              *)
(* ============================================================= *)

let bucket_delegate_count n =
  if n <= 1 then DC_1
  else if n = 2 then DC_2
  else if n <= 5 then DC_3_to_5
  else if n <= 10 then DC_6_to_10
  else if n <= 50 then DC_11_to_50
  else DC_51_plus

let bucket_round r =
  if r = 0 then R_0
  else if r = 1 then R_1
  else if r = 2 then R_2
  else if r <= 9 then R_3_to_9
  else if r <= 99 then R_10_to_99
  else R_100_plus

(* ============================================================= *)
(* Stable string serialisation (for [dump_eq_classes])            *)
(* ============================================================= *)

let str_dc = function
  | DC_1 -> "1"
  | DC_2 -> "2"
  | DC_3_to_5 -> "3-5"
  | DC_6_to_10 -> "6-10"
  | DC_11_to_50 -> "11-50"
  | DC_51_plus -> "51+"

let str_r = function
  | R_0 -> "0"
  | R_1 -> "1"
  | R_2 -> "2"
  | R_3_to_9 -> "3-9"
  | R_10_to_99 -> "10-99"
  | R_100_plus -> "100+"

let str_stake = function
  | Uniform -> "uniform"
  | Bimodal -> "bimodal"
  | PowerLaw -> "power_law"
  | SingleDominant -> "single_dominant"
  | NearEqual -> "near_equal"

let str_credit = function
  | C_all_zero -> "all_zero"
  | C_mixed_signs -> "mixed_signs"
  | C_near_neg_S -> "near_-S"
  | C_near_pos_S -> "near_+S"
  | C_at_lemma_3_1_boundary -> "at_lem31_boundary"

let str_event = function
  | Round_0_lookup -> "round_0"
  | Round_r_lookup -> "round_r"
  | Precompute_full_cycle -> "precompute"
  | Cycle_transition_event -> "transition"

let str_tie = function
  | Tie_none -> "none"
  | Tie_pair -> "pair"
  | Tie_triple_or_more -> "3+"

let str_offset = function
  | First_cycle -> "first"
  | Mid_cycle_run -> "mid"
  | Post_deactivation -> "post_deact"
  | Post_new_delegate -> "post_new"

let string_of_tuple t =
  Printf.sprintf "(%s|%s|%s|%s|%s|%s|%s)"
    (str_dc t.delegate_count)
    (str_r t.round)
    (str_stake t.stake)
    (str_credit t.credit)
    (str_event t.event)
    (str_tie t.tie)
    (str_offset t.offset)

(* ============================================================= *)
(* Hashtbl backend                                                *)
(* ============================================================= *)

let probe : (probe_tuple, int) Hashtbl.t = Hashtbl.create 1024

let observe (t : probe_tuple) : unit =
  let prev = try Hashtbl.find probe t with Not_found -> 0 in
  Hashtbl.replace probe t (prev + 1)

let dump_eq_classes (path : string) : unit =
  let oc = open_out path in
  Hashtbl.iter
    (fun tup count ->
      Printf.fprintf oc "%s %d\n" (string_of_tuple tup) count)
    probe;
  close_out oc

let eq_class_count () : int = Hashtbl.length probe

let reset () : unit = Hashtbl.reset probe
