(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** SWRR PBT generators — a GRAMMAR of stake-shape families (M1b).

    Uniform-random stake vectors are demonstrably INSUFFICIENT for SWRR: the
    F-02 counterexample (multi-scale geometric clusters) and the F-03
    counterexample (one-larger-among-equals) are STRUCTURED configurations a
    uniform sampler never hits — and validations that missed them did exactly
    that.  So coverage is driven by a grammar of parameterised families, each
    targeting a region of the entry-configuration space, plus a uniform
    baseline for breadth.

    These are PURE constructors (param → stake vector / entry [state]); they
    carry no [QCheck2] dependency, so the same families feed both the QCheck2
    quick harness and the Monolith-native long runner.  Every constructor
    yields a model [state] fed directly to the certified extraction
    [SwrrModel.tick]/[precompute_cycle] — never a reimplemented tick
    (SCREEN-FIDELITY). *)

module SM = SwrrModel
module CP = Coverage_probe

(* ============================================================= *)
(* Entry construction                                             *)
(* ============================================================= *)

(** Build a CLEAN cycle entry (all credits 0) from a stake vector.  Ids are
    [0 .. n-1] (distinct ⇒ [NoDup]); stakes are lifted to [Z.t]. *)
let mk_clean_entry (stakes : int list) : SM.state =
  List.mapi
    (fun i s -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero)
    stakes

(** A tagged stake vector: the integer stakes plus the family label the
    coverage probe records.  The entry [state] is [mk_clean_entry stakes]. *)
type shape = {stakes : int list; family : CP.stake_shape_family}

(* ============================================================= *)
(* The family grammar (param → shape)                             *)
(* ============================================================= *)

(** All stakes equal.  [gcd = unit] ⇒ short period [R = D].  *)
let homogeneous ~(d : int) ~(unit_ : int) : shape =
  {stakes = List.init d (fun _ -> max 1 unit_); family = Homogeneous}

(** [d-1] equal delegates of stake [base] plus ONE of stake [base + extra]
    (the F-03 shape: the "one larger" can win on consecutive levels). *)
let one_larger_among_equals ~(d : int) ~(base : int) ~(extra : int) : shape =
  let base = max 1 base and extra = max 1 extra in
  let equals = List.init (max 1 (d - 1)) (fun _ -> base) in
  {stakes = equals @ [base + extra]; family = One_larger_among_equals}

(** Multi-scale geometric clusters: each ratio in [ratios] repeated [mult]
    times (the F-02 shape — e.g. [1;10;100] × 3).  The scale separation is
    what defeats uniform sampling. *)
let geometric_clusters ~(ratios : int list) ~(mult : int) : shape =
  let mult = max 1 mult in
  let stakes =
    List.concat_map (fun r -> List.init mult (fun _ -> max 1 r)) ratios
  in
  {stakes; family = Geometric_clusters}

(** Skewed / mainnet-like: stake_i = [base · 2^i] (geometric power law).
    Keep [d] small to avoid int overflow. *)
let power_law ~(d : int) ~(base : int) : shape =
  let base = max 1 base in
  {stakes = List.init d (fun i -> base * (1 lsl min i 30)); family = Power_law}

(** Large-D power-law (Zipf / harmonic): stake_i = max 1 (scale / (i+1)) — a
    heavy head with a long unit tail.  Reaches the DC_51_plus delegate bucket
    (D ≥ 51) without the int overflow of [power_law]'s [2^i]; tagged
    [Power_law].  Realises the Tier-4 "50+ delegates, power-law stake
    distribution" coverage row (P1 bound). *)
let large_power_law ~(d : int) ~(scale : int) : shape =
  let d = max 1 d and scale = max 1 scale in
  {stakes = List.init d (fun i -> max 1 (scale / (i + 1))); family = Power_law}

(** Bimodal: one [whale] delegate plus [n_small] equal [small] delegates — the
    Tier-4 "one ~49% delegate, rest equal small" shape (P3 dispersion).  Tagged
    by the cap: [Over_cap] when 3·whale > S0 (the 49%-whale case), else
    [Near_cap]. *)
let bimodal ~(whale : int) ~(n_small : int) ~(small : int) : shape =
  let whale = max 1 whale and small = max 1 small in
  let smalls = List.init (max 1 n_small) (fun _ -> small) in
  let stakes = whale :: smalls in
  let s0 = List.fold_left ( + ) 0 stakes in
  let family : CP.stake_shape_family =
    if 3 * whale > s0 then Over_cap else Near_cap
  in
  {stakes; family}

(** Every stake distinct: arithmetic progression [start, start+step, …]. *)
let all_distinct ~(d : int) ~(start : int) ~(step : int) : shape =
  let start = max 1 start and step = max 1 step in
  {stakes = List.init d (fun i -> start + (i * step)); family = All_distinct}

(** Three heavy equal delegates of stake [m] plus [filler_count] unit
    fillers: [3·s_max] sits JUST below [S0] — the max-stake-third boundary
    ([cap_satisfied], [MF_at_third]/[MF_under_third]). *)
let near_cap ~(m : int) ~(filler_count : int) : shape =
  let m = max 1 m in
  let fillers = List.init (max 0 filler_count) (fun _ -> 1) in
  {stakes = [m; m; m] @ fillers; family = Near_cap}

(** A whale that OWNS more than a third: [3·whale > S0] ⇒ violates
    [max_stake_third].  Exercises the UNCONDITIONAL bounds (which must still
    hold without the cap). *)
let over_cap ~(whale : int) ~(n_small : int) ~(small : int) : shape =
  let whale = max 1 whale and small = max 1 small in
  let smalls = List.init (max 1 n_small) (fun _ -> small) in
  {stakes = whale :: smalls; family = Over_cap}

(** Scale a base shape's stakes by [factor] (>1): forces a common factor ⇒
    [gcd > 1] ⇒ reduced orbit period [R = S0/gcd < S0]. *)
let varied_gcd ~(base : shape) ~(factor : int) : shape =
  let factor = max 2 factor in
  {stakes = List.map (fun s -> s * factor) base.stakes; family = Varied_gcd}

(** Plain stake multiset supplied by the caller (uniform-random baseline). *)
let uniform_baseline ~(stakes : int list) : shape =
  let stakes = List.map (fun s -> max 1 s) stakes in
  {stakes; family = Uniform_baseline}

(* ============================================================= *)
(* Carried-credit regime                                          *)
(* ============================================================= *)

(** Run [cycles] full cycles ([cfg.r] ticks each) on the certified extraction
    and return the carried credit [state].  This is the ONLY way to reach the
    carried-over entry-credit regime honestly: the result is a reachable state
    of the real model (not a hand-poked credit vector), so the unconditional
    credit bound and conservation still hold on it. *)
let carry ~(cfg : SM.config) ~(cycles : int) (st : SM.state) : SM.state =
  let rec go n st =
    if n <= 0 then st else go (n - 1) (SM.final_credits_of cfg st)
  in
  go (max 0 cycles) st

(** Run exactly [ticks] individual [tick]s and return the resulting state.
    Used to reach a MID-ORBIT carried-credit entry: full cycles return to
    clean genesis at a period boundary ([orbit_returns_to_entry]), so a
    non-period tick count is what actually exposes non-zero carried credits.
    The result is still a reachable model state (credit bound + conservation
    hold). *)
let carry_ticks ~(cfg : SM.config) ~(ticks : int) (st : SM.state) : SM.state =
  let rec go i st =
    if i <= 0 then st
    else
      match SM.tick cfg st with None -> st | Some (_, st') -> go (i - 1) st'
  in
  go (max 0 ticks) st

(* ============================================================= *)
(* Derived structural facts (shared by oracles + probe)           *)
(* ============================================================= *)

let gcd_z (st : SM.state) : Z.t =
  List.fold_left (fun g (d : SM.delegate_state) -> Z.gcd g d.d_stake) Z.zero st

(** Orbit period [R = S0 / gcd(stakes)] as a [Z.t] (the period at which a
    clean entry returns to itself — [orbit_returns_to_entry_reduced]). *)
let reduced_period (st : SM.state) : Z.t =
  let s0 = SM.total_stake st in
  let g = gcd_z st in
  if Z.equal g Z.zero then Z.zero else Z.div s0 g

(* ============================================================= *)
(* Scenario assembly (shared by the QCheck2 + Monolith harnesses) *)
(* ============================================================= *)

let default_ticks_cap = 6000

(** A config whose cycle length [r] is ONE orbit (capped), so the
    [selected_of]-based oracles compare a full, bounded period. *)
let cfg_for ?(ticks_cap = default_ticks_cap) (entry : SM.state) : SM.config =
  let r = reduced_period entry in
  let rn =
    if Z.fits_int r && Z.to_int r > 0 then min (Z.to_int r) ticks_cap else 64
  in
  SM.make_config ~order:SM.default_int_order ~r:(Z.of_int (max 1 rn)) ()

(** [entry_of_shape sh regime] turns a generated [shape] into an
    [(entry, cfg)] pair.  [Clean] uses the genesis entry; [Carried] runs a
    MID-ORBIT (non-period) number of ticks so the entry carries non-zero
    credits (a full cycle would return to clean genesis). *)
let entry_of_shape ?(ticks_cap = default_ticks_cap) (sh : shape)
    (regime : CP.entry_credit_regime) : SM.state * SM.config =
  let clean = mk_clean_entry sh.stakes in
  let cfg = cfg_for ~ticks_cap clean in
  match regime with
  | CP.Clean -> (clean, cfg)
  | CP.Carried ->
      let r = reduced_period clean in
      let rn = if Z.fits_int r && Z.to_int r > 0 then Z.to_int r else 8 in
      let ticks = (rn / 2) + 1 in
      (carry_ticks ~cfg ~ticks clean, cfg)
