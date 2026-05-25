(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Φ_A (credit range) sweep for cycle-prefix Lyapunov candidate.

    Tests Φ_A(state) := max_i c_i − min_i c_i as a candidate Lyapunov
    function for the credit_bound chain.

    For each reachable trajectory from clean genesis, measure
      Φ_A_peak  :=  max over n ∈ [0, max_ticks] of Φ_A(state_at_step n)

    Report the worst-case Φ_A_peak / S0 ratio across the sweep, under
    two precondition filters:
    - max_stake_quarter (4·max ≤ S0) — the safe regime.
    - max_stake_third (3·max ≤ S0) — the Tenderbake-aligned regime.

    Interpretation:
    - If Φ_A_peak ≤ 2·S0 across all reachable runs → P1 holds with K ≤ 1
      (combined with sum_credits = 0 forcing max|c| ≤ range/2 + |min|).
    - If Φ_A_peak ≤ K·S0 → P1 holds with bound K/2 (after argument).
    - If Φ_A_peak blows up → angle dead. *)

open SwrrModel

let s0_min = 40
let s0_max = 100
let d_min = 4
let d_max = 9
let max_ticks = 500

type order_kind =
  | LexLT
  | Proto

let make_order ~kind ~(stakes : (delegate * Z.t) list) :
    delegate -> delegate -> bool =
  let stake_of d =
    try List.assoc d stakes with Not_found -> Z.zero
  in
  ignore stake_of;
  match kind with
  | LexLT -> ( < )
  | Proto -> fun _ _ -> false

let kind_name = function
  | LexLT -> "lex<"
  | Proto -> "proto-style"

let all_kinds = [LexLT; Proto]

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

(** Φ_A = max_i c_i - min_i c_i over the current state. *)
let phi_a (st : delegate_state list) : Z.t =
  match st with
  | [] -> Z.zero
  | d0 :: rest ->
      let init = (d0.d_credit, d0.d_credit) in
      let mx, mn =
        List.fold_left
          (fun (mx, mn) d ->
            (Z.max mx d.d_credit, Z.min mn d.d_credit))
          init rest
      in
      Z.sub mx mn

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

let run_scenario ~kind ~order s0 stakes =
  let s0_z = Z.of_int s0 in
  let st0 =
    let st = init_state stakes in
    match kind with
    | Proto -> List.rev st
    | _ -> st
  in
  let do_tick st =
    match kind with
    | Proto -> proto_tick st s0_z
    | _ -> SwrrModelZ.tick order st
  in
  let rec loop n st peak peak_n =
    if n > max_ticks then (peak, peak_n)
    else
      let cur = phi_a st in
      let new_peak, new_peak_n =
        if Z.compare cur peak > 0 then (cur, n)
        else (peak, peak_n)
      in
      match do_tick st with
      | None -> (new_peak, new_peak_n)
      | Some (_, st') -> loop (n + 1) st' new_peak new_peak_n
  in
  loop 0 st0 Z.zero 0

let sweep_with_filter ~bound_factor ~kind =
  let global_peak = ref Z.zero in
  let global_loc = ref (0, "", [], 0) in
  let total = ref 0 in
  for s0 = s0_min to s0_max do
    for d = d_min to d_max do
      if d <= s0 then begin
        let all_comps = distinct_stake_partitions s0 d in
        let comps =
          List.filter
            (fun stakes ->
              let m = List.fold_left max 0 stakes in
              bound_factor * m <= s0)
            all_comps
        in
        List.iter
          (fun stakes ->
            incr total;
            let stake_assoc =
              List.mapi (fun i s -> (i, Z.of_int s)) stakes
            in
            let order = make_order ~kind ~stakes:stake_assoc in
            let peak, peak_n = run_scenario ~kind ~order s0 stakes in
            if Z.compare peak !global_peak > 0 then begin
              global_peak := peak;
              global_loc := (s0, kind_name kind, stakes, peak_n)
            end)
          comps
      end
    done
  done;
  (!total, !global_peak, !global_loc)

let report ~bound_factor =
  Printf.printf "==== Φ_A sweep under bound %d·max ≤ S0 ====\n" bound_factor;
  let agg_peak = ref Z.zero in
  let agg_loc = ref (0, "", [], 0) in
  let agg_total = ref 0 in
  let agg_max_s0 = ref 0 in
  List.iter
    (fun kind ->
      let total, peak, (s0, ord, stakes, peak_n) =
        sweep_with_filter ~bound_factor ~kind
      in
      Printf.printf "  Order %s : %d scenarios, max Φ_A = %s (S0=%d stakes=[%s] n=%d)\n"
        (kind_name kind) total (Z.to_string peak) s0
        (String.concat ";" (List.map string_of_int stakes))
        peak_n;
      agg_total := !agg_total + total;
      if Z.compare peak !agg_peak > 0 then begin
        agg_peak := peak;
        agg_loc := (s0, ord, stakes, peak_n);
        agg_max_s0 := s0
      end)
    all_kinds;
  let s0, ord, stakes, peak_n = !agg_loc in
  let s0_z = Z.of_int s0 in
  let ratio =
    if Z.equal s0_z Z.zero then 0.0
    else Q.to_float (Q.make !agg_peak s0_z)
  in
  Printf.printf "  ==== GLOBAL bound %d ====\n" bound_factor;
  Printf.printf "  Total scenarios: %d\n" !agg_total;
  Printf.printf "  Max Φ_A across runs: %s\n" (Z.to_string !agg_peak);
  Printf.printf "  Realised at: S0=%d, order=%s, stakes=[%s], step=%d\n"
    s0 ord (String.concat ";" (List.map string_of_int stakes)) peak_n;
  Printf.printf "  Ratio Φ_A_peak / S0 = %.4f\n" ratio;
  let k_ceil =
    if Z.equal s0_z Z.zero then 0
    else
      let q, _ = Z.div_rem !agg_peak s0_z in
      Z.to_int (Z.add q (if Z.equal Z.zero (Z.rem !agg_peak s0_z) then Z.zero else Z.one))
  in
  Printf.printf "  Smallest integer K such that Φ_A ≤ K·S0 across all runs: K = %d\n\n"
    k_ceil

let () =
  Printf.printf "==== SWRR Φ_A (credit range) Lyapunov candidate sweep ====\n";
  Printf.printf "Test: bound on Φ_A = max_i c_i − min_i c_i across reachable trajectories.\n";
  Printf.printf "S0 ∈ [%d, %d], D ∈ [%d, %d], max_ticks=%d\n"
    s0_min s0_max d_min d_max max_ticks;
  Printf.printf "Two precondition filters tested: max_stake_quarter (4·max≤S0), max_stake_third (3·max≤S0).\n\n";
  report ~bound_factor:4;
  report ~bound_factor:3
