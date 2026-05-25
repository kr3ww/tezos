(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Min-credit win-frequency sweep.

    Tests whether the delegate at argmin c wins "frequently enough" to
    prevent Φ_A divergence.  For each reachable trajectory from clean
    genesis, measure:

    1. Total ticks.
    2. Number of ticks where winner == argmin c (the "min-win" count).
    3. Max gap between two consecutive min-wins (= longest stretch
       without min winning).
    4. Conditional min-win rate when Φ_A is high (> S0/2).

    Hypothesis: under max_stake_third, max_gap is bounded by a function
    of (S0, s_min), so Φ_A growth is controlled. *)

open SwrrModel

let s0_min = 40
let s0_max = 80
let d_min = 4
let d_max = 8
let max_ticks = 500

type order_kind = LexLT | Proto

let make_order ~kind ~(stakes : (delegate * Z.t) list) :
    delegate -> delegate -> bool =
  ignore stakes;
  match kind with
  | LexLT -> ( < )
  | Proto -> fun _ _ -> false

let kind_name = function LexLT -> "lex<" | Proto -> "proto-style"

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

let argmin_c (st : delegate_state list) : delegate option =
  match st with
  | [] -> None
  | d0 :: rest ->
      let best =
        List.fold_left
          (fun best d ->
            if Z.compare d.d_credit best.d_credit < 0 then d else best)
          d0 rest
      in
      Some best.d_id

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
      let min_needed_for_rest v =
        (slots - 1) * v + (slots * (slots - 1)) / 2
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

type stats = {
  total_ticks : int;
  min_wins : int;
  max_gap : int;
  high_phi_ticks : int;          (* ticks where Φ_A > S0/2 *)
  high_phi_min_wins : int;
  s_min : int;
  max_phi : Z.t;
}

let run_scenario ~kind ~order s0 stakes =
  let s0_z = Z.of_int s0 in
  let s_min = List.fold_left min max_int stakes in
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
  let half_s0 = Z.div s0_z (Z.of_int 2) in
  let rec loop n st min_wins last_min_win max_gap high_phi high_phi_min_wins max_phi =
    if n >= max_ticks then
      { total_ticks = n;
        min_wins;
        max_gap;
        high_phi_ticks = high_phi;
        high_phi_min_wins;
        s_min;
        max_phi }
    else
      let phi = phi_a st in
      let new_max_phi = if Z.compare phi max_phi > 0 then phi else max_phi in
      let is_high_phi = Z.compare phi half_s0 > 0 in
      match do_tick st with
      | None ->
          { total_ticks = n;
            min_wins;
            max_gap;
            high_phi_ticks = high_phi;
            high_phi_min_wins;
            s_min;
            max_phi = new_max_phi }
      | Some (w, st') ->
          let is_min_win =
            match argmin_c st with
            | Some m_id -> m_id = w
            | None -> false
          in
          let new_min_wins = if is_min_win then min_wins + 1 else min_wins in
          let new_last =
            if is_min_win then n else last_min_win
          in
          let cur_gap = n - last_min_win in
          let new_max_gap = if cur_gap > max_gap then cur_gap else max_gap in
          let new_high_phi = if is_high_phi then high_phi + 1 else high_phi in
          let new_high_phi_min_wins =
            if is_high_phi && is_min_win then high_phi_min_wins + 1
            else high_phi_min_wins
          in
          loop (n + 1) st' new_min_wins new_last new_max_gap new_high_phi
            new_high_phi_min_wins new_max_phi
  in
  loop 0 st0 0 0 0 0 0 Z.zero

let () =
  Printf.printf "==== SWRR min-credit win-frequency sweep ====\n";
  Printf.printf "Filter: max_stake_third (3*max ≤ S0).\n";
  Printf.printf "S0 ∈ [%d, %d], D ∈ [%d, %d], max_ticks=%d.\n\n"
    s0_min s0_max d_min d_max max_ticks;

  let aggregate = ref [] in

  List.iter
    (fun kind ->
      for s0 = s0_min to s0_max do
        for d = d_min to d_max do
          if d <= s0 then begin
            let all_comps = distinct_stake_partitions s0 d in
            let comps =
              List.filter
                (fun stakes ->
                  let m = List.fold_left max 0 stakes in
                  3 * m <= s0)
                all_comps
            in
            List.iter
              (fun stakes ->
                let stake_assoc =
                  List.mapi (fun i s -> (i, Z.of_int s)) stakes
                in
                let order = make_order ~kind ~stakes:stake_assoc in
                let s = run_scenario ~kind ~order s0 stakes in
                aggregate := (s0, kind, stakes, s) :: !aggregate)
              comps
          end
        done
      done)
    all_kinds;

  let scenarios = List.length !aggregate in
  Printf.printf "Total scenarios: %d\n\n" scenarios;

  (* Aggregate stats. *)
  let total_ticks = ref 0 in
  let total_min_wins = ref 0 in
  let total_high_phi = ref 0 in
  let total_high_phi_min_wins = ref 0 in
  let max_gap_observed = ref 0 in
  let max_gap_loc = ref (0, "", [], 0, 0) in
  let max_phi_observed = ref Z.zero in
  let max_phi_loc = ref (0, "", []) in

  List.iter
    (fun (s0, kind, stakes, s) ->
      total_ticks := !total_ticks + s.total_ticks;
      total_min_wins := !total_min_wins + s.min_wins;
      total_high_phi := !total_high_phi + s.high_phi_ticks;
      total_high_phi_min_wins := !total_high_phi_min_wins + s.high_phi_min_wins;
      if s.max_gap > !max_gap_observed then begin
        max_gap_observed := s.max_gap;
        max_gap_loc := (s0, kind_name kind, stakes, s.s_min, s.max_gap)
      end;
      if Z.compare s.max_phi !max_phi_observed > 0 then begin
        max_phi_observed := s.max_phi;
        max_phi_loc := (s0, kind_name kind, stakes)
      end)
    !aggregate;

  let s0_max_phi, ord_max_phi, stakes_max_phi = !max_phi_loc in
  let s0_gap, ord_gap, stakes_gap, s_min_gap, gap = !max_gap_loc in

  Printf.printf "Global stats:\n";
  Printf.printf "  Total ticks across all scenarios: %d\n" !total_ticks;
  Printf.printf "  Total min-wins: %d\n" !total_min_wins;
  Printf.printf "  Overall min-win rate: %.4f\n"
    (float_of_int !total_min_wins /. float_of_int !total_ticks);
  Printf.printf "  Total ticks with Φ_A > S0/2: %d\n" !total_high_phi;
  Printf.printf "  Of those, min-wins: %d\n" !total_high_phi_min_wins;
  if !total_high_phi > 0 then
    Printf.printf "  Conditional min-win rate (high-Φ): %.4f\n"
      (float_of_int !total_high_phi_min_wins /. float_of_int !total_high_phi);
  Printf.printf "\n";
  Printf.printf "Max gap between min-wins observed: %d\n" !max_gap_observed;
  Printf.printf "  Realised at: S0=%d, order=%s, stakes=[%s], s_min=%d\n"
    s0_gap ord_gap
    (String.concat ";" (List.map string_of_int stakes_gap))
    s_min_gap;
  ignore gap;
  Printf.printf "  S0 / s_min = %d (theoretical max gap for ideal SWRR)\n"
    (s0_gap / s_min_gap);
  Printf.printf "  Observed / theoretical = %.4f\n"
    (float_of_int !max_gap_observed /. float_of_int (s0_gap / s_min_gap));
  Printf.printf "\n";
  Printf.printf "Max Φ_A across all runs: %s (S0=%d, stakes=[%s])\n"
    (Z.to_string !max_phi_observed) s0_max_phi
    (String.concat ";" (List.map string_of_int stakes_max_phi));

  if !max_gap_observed * s_min_gap < 3 * s0_gap then
    Printf.printf
      "\nRESULT: ✅ max_gap * s_min < 3 · S0 → frequency hypothesis plausible.\n"
  else
    Printf.printf
      "\nRESULT: ⚠ max_gap * s_min ≥ 3 · S0 → frequency hypothesis questionable.\n"
