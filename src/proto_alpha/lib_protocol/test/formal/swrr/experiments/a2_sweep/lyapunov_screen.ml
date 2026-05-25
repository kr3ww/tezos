(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Lyapunov candidate screening.

    Runs the dynamics from clean genesis over the no-duplicate-stakes
    composition space and tests whether candidate Phi functionals are
    monotone non-increasing under [tick].  For each candidate × scenario:
      - # tick-steps where Phi strictly increases (monotonicity violation),
      - worst-case delta (max value of Phi(n+1) − Phi(n)).

    A candidate that's monotone across all reachable states is a viable
    Lyapunov for the inductive bracket+at_most_one_A2 proof.

    The candidates are stake-distinct compositions on S0 ∈ [s0_min, s0_max],
    D ∈ [d_min, d_max].  Tie-break is proto-style (history-dependent,
    mirrors swrr_sampler.ml). *)

open SwrrModel

let s0_min = 4
let s0_max = 30
let d_min = 4
let d_max = 8
let max_ticks = 600

(* When true, ignore monotonicity violations in the first [warmup_ticks]
   transient steps from genesis.  A Lyapunov for the bracket induction only
   needs to hold from n ≥ 1; the n=0 case is closed by three_distinct +
   winner_argmax + Hclean_c (see history_strong_inv_holds genesis branch). *)
let warmup_ticks = 0
(* Set to a positive integer to skip transient. *)

(* === Phi candidates =====================================================*)

(* All operate on the post-tick state at step n, with stake_total S0.
   Each returns a Q-rational (numerator over a positive denominator) since
   some candidates involve quadratic sums that can overflow plain Z. *)

(* Φ_1 = Σ c_d²  (variance proxy, denominator 1). *)
let phi_sum_c_squared (st : delegate_state list) (_s0 : Z.t) =
  List.fold_left
    (fun acc d -> Z.add acc (Z.mul d.d_credit d.d_credit))
    Z.zero st

(* Φ_2 = max(c + s) − second-max(c + s)  (top-gap). *)
let phi_top_gap (st : delegate_state list) (_s0 : Z.t) =
  let vals =
    List.map (fun d -> Z.add d.d_credit d.d_stake) st
    |> List.sort (fun a b -> Z.compare b a)
  in
  match vals with
  | x :: y :: _ -> Z.sub x y
  | [_] -> Z.zero
  | [] -> Z.zero

(* Φ_3 = max(c + s) − min(c + s)  (range). *)
let phi_range_cs (st : delegate_state list) (_s0 : Z.t) =
  match st with
  | [] -> Z.zero
  | _ ->
      let vals = List.map (fun d -> Z.add d.d_credit d.d_stake) st in
      let m = List.fold_left Z.max (List.hd vals) (List.tl vals) in
      let mn = List.fold_left Z.min (List.hd vals) (List.tl vals) in
      Z.sub m mn

(* Φ_4 = #{d : c + s ≥ S0}  (= |A2 ∪ "B+"|; case B has c+s < 0 so = |A2|). *)
let phi_a2_count (st : delegate_state list) (s0 : Z.t) =
  List.fold_left
    (fun acc d ->
      if Z.geq (Z.add d.d_credit d.d_stake) s0 then Z.add acc Z.one else acc)
    Z.zero st

(* Φ_5 = Σ_{i<j} (s_j·c_i − s_i·c_j)²  (stake-weighted cross-residue energy). *)
let phi_cross_residue (st : delegate_state list) (_s0 : Z.t) =
  let rec aux acc = function
    | [] -> acc
    | x :: rest ->
        let inner =
          List.fold_left
            (fun a y ->
              let cross = Z.sub (Z.mul y.d_stake x.d_credit)
                                (Z.mul x.d_stake y.d_credit) in
              Z.add a (Z.mul cross cross))
            Z.zero rest
        in
        aux (Z.add acc inner) rest
  in
  aux Z.zero st

(* Φ_6 = Σ |c_d|. *)
let phi_sum_abs_c (st : delegate_state list) (_s0 : Z.t) =
  List.fold_left
    (fun acc d -> Z.add acc (Z.abs d.d_credit))
    Z.zero st

(* Φ_7 = max(c + s). *)
let phi_max_cs (st : delegate_state list) (_s0 : Z.t) =
  match st with
  | [] -> Z.zero
  | _ ->
      let vals = List.map (fun d -> Z.add d.d_credit d.d_stake) st in
      List.fold_left Z.max (List.hd vals) (List.tl vals)

(* Φ_8 = Σ_d (c + s)·s  ("residue-weighted stake potential"). *)
let phi_weighted_cs (st : delegate_state list) (_s0 : Z.t) =
  List.fold_left
    (fun acc d -> Z.add acc (Z.mul (Z.add d.d_credit d.d_stake) d.d_stake))
    Z.zero st

(* Φ_9 = Σ_d max(0, c+s - S0)²  (penalty for "overshoot" past S0). *)
let phi_overshoot (st : delegate_state list) (s0 : Z.t) =
  List.fold_left
    (fun acc d ->
      let cs = Z.add d.d_credit d.d_stake in
      let over = Z.sub cs s0 in
      if Z.compare over Z.zero > 0 then Z.add acc (Z.mul over over)
      else acc)
    Z.zero st

(* Φ_10 = Σ_d (c+s−S0)²  ("centered" squared distance from boundary,
   includes both over- and under-shoot). *)
let phi_dist_S0 (st : delegate_state list) (s0 : Z.t) =
  List.fold_left
    (fun acc d ->
      let cs = Z.add d.d_credit d.d_stake in
      let diff = Z.sub cs s0 in
      Z.add acc (Z.mul diff diff))
    Z.zero st

(* Φ_11 = Σ_d c_d · s_d (linear combination, "stake-weighted credit"). *)
let phi_c_dot_s (st : delegate_state list) (_s0 : Z.t) =
  List.fold_left
    (fun acc d -> Z.add acc (Z.mul d.d_credit d.d_stake))
    Z.zero st

(* Φ_12 = #{d : c+s > 0}  (positive credit-plus-stake count). *)
let phi_positive_cs (st : delegate_state list) (_s0 : Z.t) =
  List.fold_left
    (fun acc d ->
      if Z.compare (Z.add d.d_credit d.d_stake) Z.zero > 0
      then Z.add acc Z.one else acc)
    Z.zero st

let phi_candidates =
  [
    ("phi_1_sum_c2",     phi_sum_c_squared);
    ("phi_2_top_gap",    phi_top_gap);
    ("phi_3_range_cs",   phi_range_cs);
    ("phi_4_a2_count",   phi_a2_count);
    ("phi_5_cross_res",  phi_cross_residue);
    ("phi_6_sum_abs_c",  phi_sum_abs_c);
    ("phi_7_max_cs",     phi_max_cs);
    ("phi_8_weight_cs",  phi_weighted_cs);
    ("phi_9_overshoot",  phi_overshoot);
    ("phi_10_dist_S0",   phi_dist_S0);
    ("phi_11_c_dot_s",   phi_c_dot_s);
    ("phi_12_pos_cs",    phi_positive_cs);
  ]

(* === Dynamics (proto-style tie-break, mirrors swrr_sampler.ml). =========*)

let proto_tick (state : delegate_state list) (total_stake_z : Z.t) :
    (delegate * delegate_state list) option =
  match state with
  | [] -> None
  | _ ->
      let best_opt, updated =
        List.fold_left
          (fun (best_opt, updated) d ->
            let new_d = {d with d_credit = Z.add d.d_credit d.d_stake} in
            match best_opt with
            | None -> (Some new_d, updated)
            | Some prev_best
              when Z.compare new_d.d_credit prev_best.d_credit > 0 ->
                (Some new_d, prev_best :: updated)
            | Some _ as x -> (x, new_d :: updated))
          (None, [])
          state
      in
      match best_opt with
      | None -> None
      | Some best ->
          let winner_with_reduced =
            {best with d_credit = Z.sub best.d_credit total_stake_z}
          in
          Some (best.d_id, winner_with_reduced :: updated)

let init_state stakes =
  List.mapi
    (fun i s ->
      mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero)
    stakes

let distinct_stake_partitions s0 d =
  let acc = ref [] in
  let rec gen prefix min_val remaining slots =
    if slots = 0 then begin
      if remaining = 0 then acc := List.rev prefix :: !acc
    end
    else
      let min_needed_for_rest =
        fun v -> (slots - 1) * v + (slots * (slots - 1)) / 2
      in
      let rec try_v v =
        if v > remaining then ()
        else if v + min_needed_for_rest v > remaining then ()
        else begin
          gen (v :: prefix) (v + 1) (remaining - v) (slots - 1);
          try_v (v + 1)
        end
      in
      try_v min_val
  in
  gen [] 1 s0 d;
  List.rev !acc

(* === Per-candidate aggregator ===========================================*)

type cand_stats = {
  mutable violations : int;
  mutable worst_delta : Z.t;
  mutable worst_context : string option;
}

let mk_stats () =
  {violations = 0; worst_delta = Z.zero; worst_context = None}

(* For each candidate, track (Phi(n), Phi(n+1)) deltas across the run. *)
let run_scenario ~all_stats s0 stakes =
  let s0_z = Z.of_int s0 in
  let st0 = init_state stakes |> List.rev in
  (* Initial Phi values (at n=0, before any tick). *)
  let init_vals =
    List.map (fun (_, f) -> f st0 s0_z) phi_candidates
  in
  let rec loop n prev_vals st =
    if n >= max_ticks then ()
    else
      match proto_tick st s0_z with
      | None -> ()
      | Some (_, st') ->
          let n' = n + 1 in
          let new_vals =
            List.map (fun (_, f) -> f st' s0_z) phi_candidates
          in
          if n >= warmup_ticks then
            List.iter2
              (fun ((name, _), stats) (prev_v, new_v) ->
                let delta = Z.sub new_v prev_v in
                if Z.compare delta Z.zero > 0 then begin
                  stats.violations <- stats.violations + 1;
                  if Z.compare delta stats.worst_delta > 0 then begin
                    stats.worst_delta <- delta;
                    stats.worst_context <-
                      Some
                        (Printf.sprintf
                           "S0=%d stakes=[%s] n=%d→%d Δ%s = %s"
                           s0
                           (String.concat ";"
                              (List.map string_of_int stakes))
                           n n' name (Z.to_string delta))
                  end
                end)
              (List.combine phi_candidates all_stats)
              (List.combine prev_vals new_vals);
          loop n' new_vals st'
  in
  loop 0 init_vals st0

(* === Sweep driver ========================================================*)

let () =
  Printf.printf "==== Lyapunov candidate screening (proto-style tick) ====\n";
  Printf.printf "S0 ∈ [%d, %d], D ∈ [%d, %d], max_ticks=%d\n"
    s0_min s0_max d_min d_max max_ticks;
  Printf.printf "Stake compositions: pairwise distinct positive integers.\n";
  Printf.printf "Candidates tested: %d.\n\n" (List.length phi_candidates);
  let all_stats =
    List.map (fun _ -> mk_stats ()) phi_candidates
  in
  let total = ref 0 in
  for s0 = s0_min to s0_max do
    for d = d_min to d_max do
      if d <= s0 then begin
        let comps = distinct_stake_partitions s0 d in
        List.iter
          (fun stakes ->
            incr total;
            run_scenario ~all_stats s0 stakes)
          comps
      end
    done
  done;
  Printf.printf "Scenarios swept: %d.\n\n" !total;
  Printf.printf "%-22s %-12s %s\n" "Candidate" "Violations" "Worst-Δ witness";
  Printf.printf "%-22s %-12s %s\n"
    "─────────────────────" "──────────" "───────────────";
  List.iter
    (fun ((name, _), stats) ->
      let viol_str = string_of_int stats.violations in
      let wd_str = Z.to_string stats.worst_delta in
      let ctx = match stats.worst_context with Some s -> s | None -> "—" in
      let marker = if stats.violations = 0 then "✅" else "❌" in
      Printf.printf "%-22s %-12s [%s] %s ; ctx: %s\n"
        name viol_str marker wd_str ctx)
    (List.combine phi_candidates all_stats);
  Printf.printf "\nA ✅ candidate is monotone non-increasing on the swept space.\n"
