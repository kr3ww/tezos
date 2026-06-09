(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** SWRR PBT oracles (M1c) — proven-invariant + metamorphic checks, all run
    against the certified extraction [SwrrModel] (SCREEN-FIDELITY: the model
    under test is the extracted Rocq spec, never a reimplemented tick).

    PROVEN INVARIANTS (each backed by an axiom-free theorem in [SwrrSpec.v]):
    - [credit_bound]  : every reachable post-tick credit ∈ (−S0, (D−1)·S0]
    - [P4]            : Σ credits is conserved (= 0 from a clean entry)
    - [P1]/[P3]       : |k_i(n)·S0 − n·s_i| ≤ D·S0 for every prefix n
    - exact period    : over R = S0/gcd ticks each delegate wins exactly
                        s_i/gcd times AND the state returns to the entry
                        ([orbit_returns_to_entry_reduced] +
                         [selected_count_exact_over_period])

    METAMORPHIC RELATIONS (model-vs-model — need NO proto, hence free):
    - scale invariance     : ×c on all stakes ⇒ identical selection sequence
    - list-permutation inv : reordering the delegate list ⇒ identical sequence
                            (exercises [pick_winner]'s order-independence)
    - tie-break-order inv  : a different ≺ leaves per-period win counts intact
    - determinism          : [precompute_cycle] is a function (sanity guard)

    Each oracle returns a list of [violation]s; an empty list is a pass.  The
    R-dependent oracles are skipped (recorded, never silently) when the orbit
    period exceeds [ticks_cap], so the harness only asserts what it actually
    ran. *)

module SM = SwrrModel
module Gen = Swrr_generators

type violation = {oracle : string; detail : string}

type outcome = {violations : violation list; skipped : string list}

let ok = {violations = []; skipped = []}

let merge a b =
  {violations = a.violations @ b.violations; skipped = a.skipped @ b.skipped}

let v oracle detail = {oracle; detail}

(* ============================================================= *)
(* Trajectory helpers                                            *)
(* ============================================================= *)

(** [run cfg st n] folds [SM.tick] up to [n] times from [st].  Returns the
    list of states [st_0 .. st_k] ([k ≤ n]) and the winners [w_1 .. w_k].
    Stops early only on [tick = None] (empty state — excluded by wf). *)
let run (cfg : SM.config) (st : SM.state) (n : int) :
    SM.state list * SM.delegate list =
  let rec go i st sts ws =
    if i >= n then (List.rev (st :: sts), List.rev ws)
    else
      match SM.tick cfg st with
      | None -> (List.rev (st :: sts), List.rev ws)
      | Some (w, st') -> go (i + 1) st' (st :: sts) (w :: ws)
  in
  go 0 st [] []

let credits_of (st : SM.state) : Z.t list =
  List.map (fun (d : SM.delegate_state) -> d.d_credit) st

let sum_credits (st : SM.state) : Z.t =
  List.fold_left Z.add Z.zero (credits_of st)

(* ============================================================= *)
(* Proven-invariant oracles                                      *)
(* ============================================================= *)

(** [credit_bound]: for every reachable state, −S0 < c ≤ (D−1)·S0. *)
let o_credit_bound (states : SM.state list) ~(s0 : Z.t) ~(d : int) : outcome =
  let hi = Z.mul (Z.of_int (max 0 (d - 1))) s0 in
  let bad =
    List.concat_map
      (fun st ->
        List.filter_map
          (fun (de : SM.delegate_state) ->
            let c = de.d_credit in
            if Z.gt c (Z.neg s0) && Z.leq c hi then None
            else
              Some
                (v
                   "credit_bound"
                   (Printf.sprintf
                      "id=%d c=%s not in (−%s, %s]"
                      de.d_id
                      (Z.to_string c)
                      (Z.to_string s0)
                      (Z.to_string hi))))
          st)
      states
  in
  {ok with violations = bad}

(** [P4]: Σ credits conserved across every tick (each tick adds Σs = S0 then
    removes S0). *)
let o_conservation (states : SM.state list) : outcome =
  match states with
  | [] -> ok
  | st0 :: _ ->
      let s0c = sum_credits st0 in
      let bad =
        List.filter_map
          (fun st ->
            let s = sum_credits st in
            if Z.equal s s0c then None
            else
              Some
                (v
                   "P4_conservation"
                   (Printf.sprintf
                      "Σc=%s ≠ entry Σc=%s"
                      (Z.to_string s)
                      (Z.to_string s0c))))
          states
      in
      {ok with violations = bad}

(** [P1]/[P3] discrepancy on a CLEAN entry: walking the selection sequence,
    at every prefix length n and for every delegate, |k_i·S0 − n·s_i| ≤ D·S0.
    Computed incrementally on the win sequence (independent of the credit
    field — catches a credit/selection desync in the extraction). *)
let o_discrepancy (entry : SM.state) (winners : SM.delegate list) ~(s0 : Z.t)
    ~(d : int) : outcome =
  let bound = Z.mul (Z.of_int d) s0 in
  let stake_of =
    let tbl = Hashtbl.create 16 in
    List.iter
      (fun (de : SM.delegate_state) -> Hashtbl.replace tbl de.d_id de.d_stake)
      entry ;
    fun id -> try Hashtbl.find tbl id with Not_found -> Z.zero
  in
  let counts = Hashtbl.create 16 in
  let ids = List.map (fun (de : SM.delegate_state) -> de.d_id) entry in
  let n = ref 0 in
  let viol = ref [] in
  List.iter
    (fun w ->
      incr n ;
      Hashtbl.replace
        counts
        w
        (1 + try Hashtbl.find counts w with Not_found -> 0) ;
      let nz = Z.of_int !n in
      List.iter
        (fun id ->
          let k = try Hashtbl.find counts id with Not_found -> 0 in
          let lhs =
            Z.abs (Z.sub (Z.mul (Z.of_int k) s0) (Z.mul nz (stake_of id)))
          in
          if Z.gt lhs bound then
            viol :=
              v
                "P1_P3_discrepancy"
                (Printf.sprintf
                   "n=%d id=%d |kS−ns|=%s > D·S0=%s"
                   !n
                   id
                   (Z.to_string lhs)
                   (Z.to_string bound))
              :: !viol)
        ids)
    winners ;
  {ok with violations = List.rev !viol}

(** Exact period (CLEAN entry): after R = S0/gcd ticks the state equals the
    entry, and each delegate has won exactly s_i/gcd times.  Skipped when R
    exceeds [ticks_cap]. *)
let o_exact_period (entry : SM.state) ~(cfg : SM.config) ~(ticks_cap : int) :
    outcome =
  let r = Gen.reduced_period entry in
  if (not (Z.fits_int r)) || Z.to_int r > ticks_cap || Z.leq r Z.zero then
    {ok with skipped = ["exact_period (R > ticks_cap)"]}
  else
    let rn = Z.to_int r in
    let g = Gen.gcd_z entry in
    let states, winners = run cfg entry rn in
    let final = List.nth states (List.length states - 1) in
    let return_ok = final = entry in
    let counts = Hashtbl.create 16 in
    List.iter
      (fun w ->
        Hashtbl.replace
          counts
          w
          (1 + try Hashtbl.find counts w with Not_found -> 0))
      winners ;
    let count_viol =
      List.filter_map
        (fun (de : SM.delegate_state) ->
          let expected = Z.div de.d_stake g in
          let got =
            Z.of_int (try Hashtbl.find counts de.d_id with Not_found -> 0)
          in
          if Z.equal got expected then None
          else
            Some
              (v
                 "exact_period_count"
                 (Printf.sprintf
                    "id=%d won %s times over R, expected s/gcd=%s"
                    de.d_id
                    (Z.to_string got)
                    (Z.to_string expected))))
        entry
    in
    let return_viol =
      if return_ok then []
      else [v "exact_period_return" "state_at_step R ≠ entry"]
    in
    {ok with violations = count_viol @ return_viol}

(* ============================================================= *)
(* Metamorphic oracles                                           *)
(* ============================================================= *)

let selected_ids (cfg : SM.config) (st : SM.state) : SM.delegate list =
  SM.selected_of cfg st

(** Scale invariance (CLEAN entry): multiplying every stake by [c > 1]
    multiplies every credit by [c] but preserves the argmax order, so the
    selection sequence over the same horizon is identical. *)
let o_scale_invariance (entry : SM.state) ~(cfg : SM.config) ~(c : int) :
    outcome =
  let c = max 2 c in
  let scaled =
    List.map
      (fun (de : SM.delegate_state) ->
        SM.mk_delegate_state
          ~id:de.d_id
          ~stake:(Z.mul (Z.of_int c) de.d_stake)
          ~credit:(Z.mul (Z.of_int c) de.d_credit))
      entry
  in
  if selected_ids cfg entry = selected_ids cfg scaled then ok
  else
    {
      ok with
      violations =
        [v "scale_invariance" (Printf.sprintf "×%d changed the sequence" c)];
    }

(** List-permutation invariance: [pick_winner] returns the ≺-minimum among
    credit-maximisers regardless of list order, so reversing the delegate
    list leaves the selection sequence identical (clean OR carried). *)
let o_list_perm_invariance (entry : SM.state) ~(cfg : SM.config) : outcome =
  if selected_ids cfg entry = selected_ids cfg (List.rev entry) then ok
  else
    {
      ok with
      violations = [v "list_perm_invariance" "reversal changed the sequence"];
    }

(** Tie-break-order invariance (CLEAN entry): over a full period R, each
    delegate's win count is exactly s_i/gcd whatever the tie-break ≺, so two
    different orders give identical per-id win counts.  Skipped when R >
    [ticks_cap]. *)
let o_tiebreak_invariance (entry : SM.state) ~(cfg : SM.config)
    ~(ticks_cap : int) : outcome =
  let r = Gen.reduced_period entry in
  if (not (Z.fits_int r)) || Z.to_int r > ticks_cap || Z.leq r Z.zero then
    {ok with skipped = ["tiebreak_invariance (R > ticks_cap)"]}
  else
    let rn = Z.to_int r in
    let count cfg =
      let _, ws = run cfg entry rn in
      let tbl = Hashtbl.create 16 in
      List.iter
        (fun w ->
          Hashtbl.replace
            tbl
            w
            (1 + try Hashtbl.find tbl w with Not_found -> 0))
        ws ;
      tbl
    in
    let cfg2 = SM.make_config ~order:(fun a b -> a > b) ~r:cfg.r () in
    let t1 = count cfg and t2 = count cfg2 in
    let ids = List.map (fun (de : SM.delegate_state) -> de.d_id) entry in
    let bad =
      List.filter_map
        (fun id ->
          let a = try Hashtbl.find t1 id with Not_found -> 0 in
          let b = try Hashtbl.find t2 id with Not_found -> 0 in
          if a = b then None
          else
            Some
              (v
                 "tiebreak_invariance"
                 (Printf.sprintf "id=%d counts differ %d vs %d under ≺" id a b)))
        ids
    in
    {ok with violations = bad}

(** Determinism sanity: [precompute_cycle] is a pure function. *)
let o_determinism (entry : SM.state) ~(cfg : SM.config) : outcome =
  let a = SM.selected_of cfg entry and b = SM.selected_of cfg entry in
  if a = b then ok
  else {ok with violations = [v "determinism" "two calls differed"]}

(* ============================================================= *)
(* Aggregate entry point                                         *)
(* ============================================================= *)

(** Run every applicable oracle on a single scenario.  [regime] gates the
    clean-entry-only oracles (discrepancy / exact-period / scale / tie-break),
    which rely on the entry credits being 0. *)
let check_all ~(cfg : SM.config) ~(regime : Coverage_probe.entry_credit_regime)
    ~(ticks_cap : int) (entry : SM.state) : outcome =
  let s0 = SM.total_stake entry in
  let d = List.length entry in
  (* horizon for the always-on trajectory oracles *)
  let r = Gen.reduced_period entry in
  let horizon =
    let cap = ticks_cap in
    if Z.fits_int r && Z.to_int r > 0 then min (Z.to_int r) cap else cap
  in
  let states, winners = run cfg entry horizon in
  let always =
    merge
      (o_credit_bound states ~s0 ~d)
      (merge
         (o_conservation states)
         (merge (o_list_perm_invariance entry ~cfg) (o_determinism entry ~cfg)))
  in
  let clean_only =
    match regime with
    | Coverage_probe.Carried -> ok
    | Coverage_probe.Clean ->
        merge
          (o_discrepancy entry winners ~s0 ~d)
          (merge
             (o_exact_period entry ~cfg ~ticks_cap)
             (merge
                (o_scale_invariance entry ~cfg ~c:7)
                (o_tiebreak_invariance entry ~cfg ~ticks_cap)))
  in
  merge always clean_only
