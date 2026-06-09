(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Coverage probe — Hashtbl-backed equivalence-class instrument for the
    SWRR PBT layer (M1 of the maximal-completion plan).

    SWRR's behavioural variety lives in the STATIC cycle ENTRY (stake vector
    + entry credits + delegate count + tie-break order), NOT in operation
    sequences: a cycle is a deterministic [R]-tick fold and the orbit is
    periodic.  So the eq-class axis is the ENTRY-CONFIGURATION space, not the
    conformance-era (round, selection_event, cycle_offset) tuple this module
    used before.  The refined 7-dim tuple (per
    [~/.claude/.../project-swrr-maximal-plan] M1c):

      (d_bucket,
       stake_shape_family,
       max_stake_fraction_bucket,
       cap_satisfied?,
       period_class            [R = S0  vs  R < S0],
       entry_credit_regime     [clean | carried],
       n_distinct_stakes_bucket)

    [round] is dropped: deeper rounds are the deterministic cyclic shift
    [(level + 3·round) mod B] of the round-0 sequence — no behavioural signal.

    All structural dimensions are computed from the EXTRACTED model's entry
    [state] (SCREEN-FIDELITY: the probe classifies the very inputs fed to
    [SwrrModel.tick]/[precompute_cycle]).  The two non-structural dimensions
    ([stake_shape_family], [entry_credit_regime]) are supplied by the
    generator that built the entry.

    Eq-class count over time tracks domain saturation; plateau across three
    long-duration runs at ±2% (no new generator path) is the lock-eligibility
    criterion (apparatus [docs/coverage.md]; [/formal-check] step 5). *)

module SM = SwrrModel

(* ============================================================= *)
(* Project-specific eq-class tuple                                *)
(* ============================================================= *)

type d_bucket =
  | DC_1
  | DC_2
  | DC_3_to_5
  | DC_6_to_10
  | DC_11_to_50
  | DC_51_plus

(** The stake-shape GRAMMAR families the generators emit.  Not inferred from
    the state (several families overlap structurally — e.g. a homogeneous
    vector is also "all-equal near-cap" at D = 3); the generator tags it. *)
type stake_shape_family =
  | Homogeneous  (** all stakes equal *)
  | One_larger_among_equals  (** F-03 counterexample shape *)
  | Geometric_clusters  (** F-02 shape: (1,10,100,…) × k multiplicities *)
  | Power_law  (** skewed / mainnet-like *)
  | All_distinct  (** every stake different *)
  | Near_cap  (** 3·s_max ≈ S0 (max-stake-third boundary) *)
  | Over_cap
      (** 3·s_max > S0 (violates max_stake_third; tests the
                  UNCONDITIONAL bounds) *)
  | Varied_gcd  (** stakes share a common factor ⇒ R < S0 *)
  | Uniform_baseline  (** plain uniform-random multiset *)
  | Other

(** [max_stake_fraction_bucket]: where the heaviest delegate sits relative to
    the BFT third.  Boundaries are exact (computed by integer cross-multiply,
    no float). *)
type max_frac_bucket =
  | MF_under_third  (** 3·s_max < S0 *)
  | MF_at_third  (** 3·s_max = S0 (the cap, tight) *)
  | MF_third_to_half  (** (1/3, 1/2] *)
  | MF_half_to_twothirds  (** (1/2, 2/3] *)
  | MF_above_twothirds  (** > 2/3 (a near-dominant whale) *)

type period_class =
  | Coprime  (** gcd(stakes) = 1 ⇒ orbit period R = S0 *)
  | Reduced  (** gcd(stakes) > 1 ⇒ R = S0/gcd < S0 *)

type entry_credit_regime =
  | Clean  (** all entry credits 0 (clean genesis) *)
  | Carried  (** non-zero entry credits carried from a prior cycle *)

type n_distinct_bucket = ND_1 | ND_2 | ND_3_to_5 | ND_6_plus

type probe_tuple = {
  d : d_bucket;
  family : stake_shape_family;
  max_frac : max_frac_bucket;
  cap_satisfied : bool;
  period : period_class;
  regime : entry_credit_regime;
  n_distinct : n_distinct_bucket;
}

(* ============================================================= *)
(* Bucketing helpers                                              *)
(* ============================================================= *)

let bucket_d n =
  if n <= 1 then DC_1
  else if n = 2 then DC_2
  else if n <= 5 then DC_3_to_5
  else if n <= 10 then DC_6_to_10
  else if n <= 50 then DC_11_to_50
  else DC_51_plus

let bucket_n_distinct n =
  if n <= 1 then ND_1
  else if n = 2 then ND_2
  else if n <= 5 then ND_3_to_5
  else ND_6_plus

(* All comparisons are exact integer cross-multiplies on [Z.t]. *)
let bucket_max_frac ~(s_max : Z.t) ~(s0 : Z.t) : max_frac_bucket =
  let three_max = Z.mul (Z.of_int 3) s_max in
  let two_max = Z.mul (Z.of_int 2) s_max in
  let two_s0 = Z.mul (Z.of_int 2) s0 in
  if Z.lt three_max s0 then MF_under_third
  else if Z.equal three_max s0 then MF_at_third
  else if Z.leq two_max s0 then MF_third_to_half (* (1/3, 1/2] *)
  else if Z.leq three_max two_s0 then MF_half_to_twothirds (* (1/2, 2/3] *)
  else MF_above_twothirds (* > 2/3 *)

(* ============================================================= *)
(* Classification of an entry state                               *)
(* ============================================================= *)

let stakes_of (st : SM.state) : Z.t list =
  List.map (fun (d : SM.delegate_state) -> d.d_stake) st

let gcd_list (xs : Z.t list) : Z.t = List.fold_left Z.gcd Z.zero xs

(** [classify st ~family ~regime] computes the eq-class tuple for an entry
    [state].  [regime] may be [Clean] (caller asserts genesis) — but when the
    state itself shows a non-zero entry credit we upgrade to [Carried] so a
    mislabelled generator can never under-report carried coverage. *)
let classify (st : SM.state) ~(family : stake_shape_family)
    ~(regime : entry_credit_regime) : probe_tuple =
  let n = List.length st in
  let stakes = stakes_of st in
  let s0 = List.fold_left Z.add Z.zero stakes in
  let s_max = List.fold_left Z.max Z.zero stakes in
  let n_distinct = List.sort_uniq Z.compare stakes |> List.length in
  let g = gcd_list stakes in
  let period = if Z.equal g Z.one then Coprime else Reduced in
  let cap_satisfied = Z.leq (Z.mul (Z.of_int 3) s_max) s0 in
  let regime =
    if
      regime = Clean
      && List.exists
           (fun (d : SM.delegate_state) -> not (Z.equal d.d_credit Z.zero))
           st
    then Carried
    else regime
  in
  {
    d = bucket_d n;
    family;
    max_frac = bucket_max_frac ~s_max ~s0;
    cap_satisfied;
    period;
    regime;
    n_distinct = bucket_n_distinct n_distinct;
  }

(* ============================================================= *)
(* Stable string serialisation (for [dump_eq_classes])            *)
(* ============================================================= *)

let str_d = function
  | DC_1 -> "1"
  | DC_2 -> "2"
  | DC_3_to_5 -> "3-5"
  | DC_6_to_10 -> "6-10"
  | DC_11_to_50 -> "11-50"
  | DC_51_plus -> "51+"

let str_family = function
  | Homogeneous -> "homog"
  | One_larger_among_equals -> "one_larger"
  | Geometric_clusters -> "geom_clusters"
  | Power_law -> "power_law"
  | All_distinct -> "all_distinct"
  | Near_cap -> "near_cap"
  | Over_cap -> "over_cap"
  | Varied_gcd -> "varied_gcd"
  | Uniform_baseline -> "uniform"
  | Other -> "other"

let str_max_frac = function
  | MF_under_third -> "<1/3"
  | MF_at_third -> "=1/3"
  | MF_third_to_half -> "1/3-1/2"
  | MF_half_to_twothirds -> "1/2-2/3"
  | MF_above_twothirds -> ">2/3"

let str_period = function Coprime -> "R=S0" | Reduced -> "R<S0"

let str_regime = function Clean -> "clean" | Carried -> "carried"

let str_n_distinct = function
  | ND_1 -> "1"
  | ND_2 -> "2"
  | ND_3_to_5 -> "3-5"
  | ND_6_plus -> "6+"

let string_of_tuple t =
  Printf.sprintf
    "(%s|%s|%s|cap=%b|%s|%s|nd=%s)"
    (str_d t.d)
    (str_family t.family)
    (str_max_frac t.max_frac)
    t.cap_satisfied
    (str_period t.period)
    (str_regime t.regime)
    (str_n_distinct t.n_distinct)

(* ============================================================= *)
(* Hashtbl backend                                                *)
(* ============================================================= *)

let probe : (probe_tuple, int) Hashtbl.t = Hashtbl.create 1024

let observe (t : probe_tuple) : unit =
  let prev = try Hashtbl.find probe t with Not_found -> 0 in
  Hashtbl.replace probe t (prev + 1)

(** Convenience: classify an entry [state] and record it in one call. *)
let observe_entry (st : SM.state) ~(family : stake_shape_family)
    ~(regime : entry_credit_regime) : unit =
  observe (classify st ~family ~regime)

let dump_eq_classes (path : string) : unit =
  let oc = open_out path in
  Hashtbl.iter
    (fun tup count -> Printf.fprintf oc "%s %d\n" (string_of_tuple tup) count)
    probe ;
  close_out oc

let eq_class_count () : int = Hashtbl.length probe

let reset () : unit = Hashtbl.reset probe
