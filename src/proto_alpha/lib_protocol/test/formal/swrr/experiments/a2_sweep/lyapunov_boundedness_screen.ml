(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Lyapunov candidate BOUNDEDNESS + per-tick DELTA screen.

    Companion to [lyapunov_screen.ml] (strict-monotonicity, no candidate
    qualified).  For each candidate Phi:

      1. BOUNDEDNESS: max_Phi observed per S0, normalised by S0^k to test
         whether Phi(st) ≤ C·S0^k for an empirical constant C.

      2. PER-TICK DELTA: at each tick, classify by argmax-c-wins vs
         argmax-c-loses, compute Delta_Phi.  A Lyapunov candidate has
         expected behaviour:
            - Avg Delta < 0 at argmax-c-wins (compensating).
            - Avg Delta > 0 at argmax-c-loses (growth).
            - Sum over a long trajectory ≈ 0 (steady-state).

    Sampling: distinct-stake partitions; at most [max_partitions_per_cell]
    per (S0, D) cell, biased toward enumeration order (smallest first). *)

open SwrrModel

let s0_min = 10
let s0_max = 150
let d_min = 4
let d_max = 8
let max_ticks = 1200
let max_partitions_per_cell = 1000

(* === Phi candidates ====================================================== *)

let phi_1_sum_c2 st _s0 =
  List.fold_left (fun a d -> Z.add a (Z.mul d.d_credit d.d_credit)) Z.zero st

let phi_3_range_cs st _s0 =
  match st with
  | [] -> Z.zero
  | _ ->
      let vs = List.map (fun d -> Z.add d.d_credit d.d_stake) st in
      let m = List.fold_left Z.max (List.hd vs) (List.tl vs) in
      let mn = List.fold_left Z.min (List.hd vs) (List.tl vs) in
      Z.sub m mn

let phi_6_sum_abs_c st _s0 =
  List.fold_left (fun a d -> Z.add a (Z.abs d.d_credit)) Z.zero st

let phi_7_max_cs st _s0 =
  match st with
  | [] -> Z.zero
  | _ ->
      let vs = List.map (fun d -> Z.add d.d_credit d.d_stake) st in
      List.fold_left Z.max (List.hd vs) (List.tl vs)

let phi_13_pos_stake_c st _s0 =
  List.fold_left
    (fun a d ->
      let pos_c = Z.max d.d_credit Z.zero in
      Z.add a (Z.mul d.d_stake pos_c))
    Z.zero st

let phi_14_phi_a st _s0 =
  match st with
  | [] -> Z.zero
  | _ ->
      let cs = List.map (fun d -> d.d_credit) st in
      let m = List.fold_left Z.max (List.hd cs) (List.tl cs) in
      let mn = List.fold_left Z.min (List.hd cs) (List.tl cs) in
      Z.sub m mn

let phi_15_stake_weighted_l1 st _s0 =
  List.fold_left
    (fun a d -> Z.add a (Z.mul d.d_stake (Z.abs d.d_credit))) Z.zero st

let phi_candidates =
  [
    ("phi_1_sum_c2",       phi_1_sum_c2,           2);
    ("phi_3_range_cs",     phi_3_range_cs,         1);
    ("phi_6_sum_abs_c",    phi_6_sum_abs_c,        1);
    ("phi_7_max_cs",       phi_7_max_cs,           1);
    ("phi_13_pos_stake_c", phi_13_pos_stake_c,     2);
    ("phi_14_phi_a (*)",   phi_14_phi_a,           1);
    ("phi_15_stake_w_l1",  phi_15_stake_weighted_l1, 2);
  ]

(* === Dynamics ============================================================ *)

let proto_tick state total_stake_z =
  match state with
  | [] -> None
  | _ ->
      let best_opt, updated =
        List.fold_left
          (fun (best_opt, updated) d ->
            let new_d = {d with d_credit = Z.add d.d_credit d.d_stake} in
            match best_opt with
            | None -> (Some new_d, updated)
            | Some prev_best when Z.compare new_d.d_credit prev_best.d_credit > 0 ->
                (Some new_d, prev_best :: updated)
            | Some _ as x -> (x, new_d :: updated))
          (None, []) state
      in
      match best_opt with
      | None -> None
      | Some best ->
          let winner = {best with d_credit = Z.sub best.d_credit total_stake_z} in
          Some (best.d_id, winner :: updated)

let init_state stakes =
  List.mapi
    (fun i s -> mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero)
    stakes

(* Capped enumeration: returns at most [max_partitions_per_cell] distinct-
   stake partitions of s0 into d parts, biased toward enumeration order. *)
let distinct_stake_partitions_capped s0 d =
  let acc = ref [] in
  let count = ref 0 in
  let cap_hit = ref false in
  let rec gen prefix min_val remaining slots =
    if !cap_hit then ()
    else if slots = 0 then begin
      if remaining = 0 then begin
        acc := List.rev prefix :: !acc;
        incr count;
        if !count >= max_partitions_per_cell then cap_hit := true
      end
    end
    else
      let min_needed v = (slots - 1) * v + (slots * (slots - 1)) / 2 in
      let rec try_v v =
        if !cap_hit || v > remaining || v + min_needed v > remaining then ()
        else begin
          gen (v :: prefix) (v + 1) (remaining - v) (slots - 1);
          try_v (v + 1)
        end
      in
      try_v min_val
  in
  gen [] 1 s0 d;
  List.rev !acc

(* === argmax-c-win detection ============================================== *)

let max_credit (st : delegate_state list) : Z.t =
  match st with
  | [] -> Z.zero
  | d :: rest ->
      List.fold_left (fun acc d -> Z.max acc d.d_credit) d.d_credit rest

let credit_of_id (st : delegate_state list) (id : delegate) : Z.t =
  match List.find_opt (fun d -> d.d_id = id) st with
  | Some d -> d.d_credit
  | None -> Z.zero

(* === Per-(candidate × S0) BOUNDEDNESS stats ============================== *)

let per_s0_max : (string * int, Z.t * string * int) Hashtbl.t =
  Hashtbl.create 1024

let update_max ~cand_name ~s0 ~phi_val ~ctx ~n =
  let key = (cand_name, s0) in
  match Hashtbl.find_opt per_s0_max key with
  | None -> Hashtbl.add per_s0_max key (phi_val, ctx, n)
  | Some (prev, _, _) when Z.compare phi_val prev > 0 ->
      Hashtbl.replace per_s0_max key (phi_val, ctx, n)
  | _ -> ()

(* === Per-candidate DELTA stats (aggregated across all S0) ================ *)

type delta_stats = {
  mutable n_wins : int;
  mutable n_loses : int;
  mutable sum_delta_wins : Z.t;
  mutable sum_delta_loses : Z.t;
  mutable max_delta_wins : Z.t;
  mutable max_delta_loses : Z.t;
  mutable min_delta_wins : Z.t;
  mutable min_delta_loses : Z.t;
  mutable initialised : bool;
}

let mk_delta_stats () =
  {n_wins = 0; n_loses = 0;
   sum_delta_wins = Z.zero; sum_delta_loses = Z.zero;
   max_delta_wins = Z.zero; max_delta_loses = Z.zero;
   min_delta_wins = Z.zero; min_delta_loses = Z.zero;
   initialised = false}

let update_delta stats ~is_win ~delta =
  if is_win then begin
    stats.n_wins <- stats.n_wins + 1;
    stats.sum_delta_wins <- Z.add stats.sum_delta_wins delta;
    if not stats.initialised then begin
      stats.max_delta_wins <- delta;
      stats.min_delta_wins <- delta
    end else begin
      if Z.compare delta stats.max_delta_wins > 0 then
        stats.max_delta_wins <- delta;
      if Z.compare delta stats.min_delta_wins < 0 then
        stats.min_delta_wins <- delta
    end
  end else begin
    stats.n_loses <- stats.n_loses + 1;
    stats.sum_delta_loses <- Z.add stats.sum_delta_loses delta;
    if not stats.initialised then begin
      stats.max_delta_loses <- delta;
      stats.min_delta_loses <- delta
    end else begin
      if Z.compare delta stats.max_delta_loses > 0 then
        stats.max_delta_loses <- delta;
      if Z.compare delta stats.min_delta_loses < 0 then
        stats.min_delta_loses <- delta
    end
  end;
  stats.initialised <- true

let delta_stats_table : (string, delta_stats) Hashtbl.t =
  Hashtbl.create 16

let () =
  List.iter
    (fun (name, _, _) -> Hashtbl.add delta_stats_table name (mk_delta_stats ()))
    phi_candidates

(* === Bucketed Δ(Σc²) tracking ============================================
   For each tick, classify Σc²(pre)/S0² into a bucket of width 0.25.
   Within each bucket, track avg Δ(Σc²) split by argmax-c-win vs -lose.
   Hypothesis: in upper buckets (e.g. Σc² ≥ 1.0·S0²), avg-Δ goes strictly
   negative ⟹ sub-level-set Lyapunov property holds, giving a formal target. *)

let n_buckets = 9                       (* covers ratio 0.0 .. 2.25 *)
let bucket_width = 0.25

type sub_bucket = {
  mutable n : int;
  mutable sum_delta : Z.t;
  mutable max_delta : Z.t;
  mutable min_delta : Z.t;
  mutable init : bool;
}

let mk_sub () =
  {n = 0; sum_delta = Z.zero;
   max_delta = Z.zero; min_delta = Z.zero; init = false}

let update_sub b delta =
  b.n <- b.n + 1;
  b.sum_delta <- Z.add b.sum_delta delta;
  if not b.init then begin
    b.max_delta <- delta; b.min_delta <- delta; b.init <- true
  end else begin
    if Z.compare delta b.max_delta > 0 then b.max_delta <- delta;
    if Z.compare delta b.min_delta < 0 then b.min_delta <- delta
  end

type bucket_triple = {all : sub_bucket; wins : sub_bucket; loses : sub_bucket}
let mk_triple () = {all = mk_sub (); wins = mk_sub (); loses = mk_sub ()}

let sumc2_buckets : bucket_triple array =
  Array.init n_buckets (fun _ -> mk_triple ())

let ratio_to_bucket r =
  let idx = int_of_float (r /. bucket_width) in
  if idx < 0 then 0
  else if idx >= n_buckets then n_buckets - 1
  else idx

let update_buckets idx ~is_win delta =
  update_sub sumc2_buckets.(idx).all delta;
  if is_win then update_sub sumc2_buckets.(idx).wins delta
  else update_sub sumc2_buckets.(idx).loses delta

let run_scenario s0 stakes =
  let s0_z = Z.of_int s0 in
  let st0 = init_state stakes |> List.rev in
  let scenario_ctx =
    Printf.sprintf "S0=%d stakes=[%s]" s0
      (String.concat ";" (List.map string_of_int stakes))
  in
  (* Pre-compute initial Phi values (n=0). *)
  let init_phis =
    List.map (fun (name, f, _) -> (name, f st0 s0_z)) phi_candidates
  in
  let rec loop n prev_phis st =
    if n >= max_ticks then ()
    else
      match proto_tick st s0_z with
      | None -> ()
      | Some (winner_id, st') ->
          let n' = n + 1 in
          (* Detect argmax-c-win: winner's pre-tick credit = max_c(st). *)
          let pre_max_c = max_credit st in
          let pre_w_c = credit_of_id st winner_id in
          let is_win = Z.equal pre_w_c pre_max_c in
          (* Compute new Phi values, update max + delta stats. *)
          let new_phis =
            List.map
              (fun (name, f, _exp) ->
                let v_new = f st' s0_z in
                update_max ~cand_name:name ~s0 ~phi_val:v_new
                  ~ctx:scenario_ctx ~n:n';
                let v_prev = List.assoc name prev_phis in
                let delta = Z.sub v_new v_prev in
                let dstats = Hashtbl.find delta_stats_table name in
                update_delta dstats ~is_win ~delta;
                (name, v_new))
              phi_candidates
          in
          (* Bucket Δ(Σc²) by Σc²(pre) / S0² ratio. *)
          (let sumc2_pre = List.assoc "phi_1_sum_c2" prev_phis in
           let sumc2_post = List.assoc "phi_1_sum_c2" new_phis in
           let s0_sq = s0 * s0 in
           let pre_int =
             try Z.to_int sumc2_pre with Z.Overflow -> max_int
           in
           let ratio = float_of_int pre_int /. float_of_int s0_sq in
           let idx = ratio_to_bucket ratio in
           let delta = Z.sub sumc2_post sumc2_pre in
           update_buckets idx ~is_win delta);
          loop n' new_phis st'
  in
  loop 0 init_phis st0

let pow_int base exp =
  let rec aux acc n = if n = 0 then acc else aux (acc * base) (n - 1) in
  aux 1 exp

(* === Sweep driver + output ============================================== *)

let () =
  Printf.printf "==== Lyapunov BOUNDEDNESS + DELTA screen (proto-style tick) ====\n";
  Printf.printf "S0 ∈ [%d, %d], D ∈ [%d, %d], max_ticks=%d, partition cap = %d\n"
    s0_min s0_max d_min d_max max_ticks max_partitions_per_cell;
  Printf.printf "Candidates tested: %d.\n\n" (List.length phi_candidates);
  let total = ref 0 in
  for s0 = s0_min to s0_max do
    for d = d_min to d_max do
      if d <= s0 then begin
        let comps = distinct_stake_partitions_capped s0 d in
        List.iter (fun stakes -> incr total; run_scenario s0 stakes) comps
      end
    done
  done;
  Printf.printf "Scenarios swept: %d.\n\n" !total;
  (* === BOUNDEDNESS TABLE === *)
  let sample_s0s = [15; 30; 60; 100; 150] in
  Printf.printf "=== BOUNDEDNESS: max_Φ per S0 (D, stakes marginalised) ===\n\n";
  Printf.printf "%-22s" "Candidate";
  List.iter (fun s0 -> Printf.printf " %-14s" (Printf.sprintf "S0=%d (Φ/S0^k)" s0)) sample_s0s;
  Printf.printf " Trend\n";
  Printf.printf "%-22s" (String.make 22 '-');
  List.iter (fun _ -> Printf.printf " %-14s" (String.make 14 '-')) sample_s0s;
  Printf.printf " %s\n" (String.make 30 '-');
  List.iter
    (fun (name, _, exp) ->
      Printf.printf "%-22s" name;
      let ratios = ref [] in
      List.iter
        (fun s0 ->
          match Hashtbl.find_opt per_s0_max (name, s0) with
          | None -> Printf.printf " %-14s" "—"
          | Some (v, _, _) ->
              let v_int = try Z.to_int v with Z.Overflow -> 999_999_999 in
              let denom = pow_int s0 exp in
              let r = float_of_int v_int /. float_of_int denom in
              ratios := r :: !ratios;
              Printf.printf " %-14s"
                (Printf.sprintf "%d (%.2f)" v_int r))
        sample_s0s;
      let rs = List.rev !ratios in
      let trend =
        match rs with
        | [] | [_] -> "—"
        | _ ->
            let r0 = List.hd rs in
            let r_last = List.nth rs (List.length rs - 1) in
            if r0 = 0.0 then "▲"
            else
              let g = r_last /. r0 in
              if g < 1.3 then Printf.sprintf "STABLE  (%.2fx, exp=%d)" g exp
              else if g < 2.0 then Printf.sprintf "saturating (%.2fx, exp=%d)" g exp
              else Printf.sprintf "DRIFTING (%.2fx, exp=%d)" g exp
      in
      Printf.printf " %s\n" trend)
    phi_candidates;
  Printf.printf "\nphi_14_phi_a (*) is Φ_A itself; phi_a_sweep reports ≤ 1.61·S0 over 5M runs.\n\n";
  (* === DELTA STATS TABLE === *)
  Printf.printf "=== PER-TICK DELTAS: avg Δ_Φ at argmax-c-WINS vs -LOSES ===\n\n";
  Printf.printf "%-22s | %-18s | %-18s | %s\n"
    "Candidate" "argmax-c-WINS" "argmax-c-LOSES" "Lyapunov verdict";
  Printf.printf "%-22s | %-18s | %-18s | %s\n"
    "" "(n; avg; min/max)" "(n; avg; min/max)" "";
  Printf.printf "%s\n" (String.make 110 '-');
  List.iter
    (fun (name, _, _) ->
      let s = Hashtbl.find delta_stats_table name in
      let avg_w =
        if s.n_wins = 0 then 0.0
        else
          (try Z.to_float s.sum_delta_wins with _ -> 0.0)
          /. float_of_int s.n_wins
      in
      let avg_l =
        if s.n_loses = 0 then 0.0
        else
          (try Z.to_float s.sum_delta_loses with _ -> 0.0)
          /. float_of_int s.n_loses
      in
      let wins_str =
        Printf.sprintf "%d; %+.2f; [%s,%s]"
          s.n_wins avg_w
          (Z.to_string s.min_delta_wins) (Z.to_string s.max_delta_wins)
      in
      let loses_str =
        Printf.sprintf "%d; %+.2f; [%s,%s]"
          s.n_loses avg_l
          (Z.to_string s.min_delta_loses) (Z.to_string s.max_delta_loses)
      in
      let verdict =
        if avg_w < -1e-6 && avg_l > 1e-6 then
          Printf.sprintf "CANDIDATE ✓  (drop %.2f / gain %.2f)" (-.avg_w) avg_l
        else if avg_w > 1e-6 then
          "✗ grows at wins"
        else if avg_l < -1e-6 then
          "✗ shrinks at loses"
        else "neutral"
      in
      Printf.printf "%-22s | %-18s | %-18s | %s\n"
        name wins_str loses_str verdict)
    phi_candidates;
  Printf.printf "\nA CANDIDATE has: avg-Δ < 0 at argmax-c-wins AND avg-Δ > 0 at argmax-c-loses.\n";
  Printf.printf "Steady-state check: total drift n_wins·avg_w + n_loses·avg_l ≈ 0 over long trajectories.\n";
  (* === BUCKETED Δ(Σc²) — SUB-LEVEL-SET TEST === *)
  Printf.printf "\n=== BUCKETED Δ(Σ c²): sub-level-set Lyapunov test ===\n\n";
  Printf.printf "For each bucket of Σc²(pre)/S0², avg Δ(Σc²) over the ticks in that bucket.\n";
  Printf.printf "Hypothesis: if avg-Δ strictly < 0 in upper buckets, Σ c² has sub-level-set\n";
  Printf.printf "Lyapunov property — Σc² > K·S0² forces Σc² to decrease.\n\n";
  Printf.printf "%-18s | %-22s | %-22s | %-22s | %s\n"
    "Bucket Σc²/S0²" "ALL ticks (n; avg-Δ)" "argmax-c-WINS (n; avg)" "argmax-c-LOSES (n; avg)" "Verdict";
  Printf.printf "%s\n" (String.make 130 '-');
  Array.iteri
    (fun i triple ->
      let lo = float_of_int i *. bucket_width in
      let hi = lo +. bucket_width in
      let label =
        if i = n_buckets - 1 then
          Printf.sprintf "[%.2f, ∞)" lo
        else
          Printf.sprintf "[%.2f, %.2f)" lo hi
      in
      let avg b =
        if b.n = 0 then None
        else
          let total =
            try Z.to_float b.sum_delta with _ -> 0.0
          in
          Some (total /. float_of_int b.n)
      in
      let avg_all = avg triple.all in
      let avg_w = avg triple.wins in
      let avg_l = avg triple.loses in
      let fmt_n_avg b av =
        match av with
        | None -> "—"
        | Some a -> Printf.sprintf "%d; %+.2f" b.n a
      in
      let verdict =
        match avg_all with
        | None -> "(empty)"
        | Some a when a < -1.0 ->
            Printf.sprintf "SHRINKS ✓ (%.1f)" a
        | Some a when a > 1.0 ->
            Printf.sprintf "grows (%.1f)" a
        | Some a ->
            Printf.sprintf "~neutral (%.2f)" a
      in
      Printf.printf "%-18s | %-22s | %-22s | %-22s | %s\n"
        label
        (fmt_n_avg triple.all avg_all)
        (fmt_n_avg triple.wins avg_w)
        (fmt_n_avg triple.loses avg_l)
        verdict)
    sumc2_buckets;
  Printf.printf "\nSub-level-set property holds if there's a threshold K such that\n";
  Printf.printf "for all buckets above K·S0², avg-Δ(Σc²) < 0 → that K bounds Σc².\n"
