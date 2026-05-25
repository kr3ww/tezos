(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Sweep mesurant la fréquence à laquelle winner == argmax c.

    Hypothèse à tester : sous max_stake_third + clean genesis, la fréquence
    "winner == argmax c" est suffisamment haute pour borner Φ_A.

    À chaque tick :
    - argmax_c = délégué avec c maximal (avant tick).
    - winner = pick_winner (argmax de c + s).
    - Track:
      * total ticks
      * ticks where winner == argmax c ("argmax-c-win")
      * max gap between argmax-c-wins
      * Δ max c per tick (gain when argmax-c doesn't win, drop when it does)

    Objectif : confirmer un cycle de fréquence borné où argmax c gagne assez
    souvent pour borner max c. *)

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

let argmax_c (st : delegate_state list) : delegate option =
  match st with
  | [] -> None
  | d0 :: rest ->
      let best =
        List.fold_left
          (fun best d ->
            if Z.compare d.d_credit best.d_credit > 0 then d else best)
          d0 rest
      in
      Some best.d_id

let max_c (st : delegate_state list) : Z.t =
  match st with
  | [] -> Z.zero
  | d0 :: rest ->
      List.fold_left
        (fun mx d -> Z.max mx d.d_credit)
        d0.d_credit rest

let min_c (st : delegate_state list) : Z.t =
  match st with
  | [] -> Z.zero
  | d0 :: rest ->
      List.fold_left
        (fun mn d -> Z.min mn d.d_credit)
        d0.d_credit rest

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
  argmax_c_wins : int;
  max_gap : int;
  max_phi : Z.t;
  (* When argmax_c wins, how much does max c drop? *)
  total_drops_when_argmax_wins : Z.t;
  (* When argmax_c doesn't win, how much does max c grow? *)
  total_grows_when_argmax_loses : Z.t;
  (* Per-tick: did max c actually decrease or stay same? *)
  ticks_max_c_decreased : int;
  ticks_max_c_stayed : int;
  ticks_max_c_increased : int;
}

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
  let rec loop n st argmax_wins last_argmax_win max_gap max_phi
                drops_argmax grows_loses dec stay inc =
    if n >= max_ticks then
      { total_ticks = n;
        argmax_c_wins = argmax_wins;
        max_gap;
        max_phi;
        total_drops_when_argmax_wins = drops_argmax;
        total_grows_when_argmax_loses = grows_loses;
        ticks_max_c_decreased = dec;
        ticks_max_c_stayed = stay;
        ticks_max_c_increased = inc; }
    else
      let phi = Z.sub (max_c st) (min_c st) in
      let new_max_phi = if Z.compare phi max_phi > 0 then phi else max_phi in
      let argmax_pre = argmax_c st in
      let max_c_before = max_c st in
      match do_tick st with
      | None ->
          { total_ticks = n;
            argmax_c_wins = argmax_wins;
            max_gap;
            max_phi = new_max_phi;
            total_drops_when_argmax_wins = drops_argmax;
            total_grows_when_argmax_loses = grows_loses;
            ticks_max_c_decreased = dec;
            ticks_max_c_stayed = stay;
            ticks_max_c_increased = inc; }
      | Some (w, st') ->
          let is_argmax_win =
            match argmax_pre with Some a -> a = w | None -> false
          in
          let new_argmax_wins =
            if is_argmax_win then argmax_wins + 1 else argmax_wins
          in
          let new_last =
            if is_argmax_win then n else last_argmax_win
          in
          let cur_gap = n - last_argmax_win in
          let new_max_gap = if cur_gap > max_gap then cur_gap else max_gap in
          let max_c_after = max_c st' in
          let delta = Z.sub max_c_after max_c_before in
          let new_drops, new_grows =
            if is_argmax_win then
              (Z.add drops_argmax (Z.abs delta), grows_loses)
            else
              (drops_argmax, Z.add grows_loses delta)
          in
          let new_dec, new_stay, new_inc =
            let c = Z.compare delta Z.zero in
            if c < 0 then (dec + 1, stay, inc)
            else if c = 0 then (dec, stay + 1, inc)
            else (dec, stay, inc + 1)
          in
          loop (n + 1) st' new_argmax_wins new_last new_max_gap new_max_phi
            new_drops new_grows new_dec new_stay new_inc
  in
  loop 0 st0 0 0 0 Z.zero Z.zero Z.zero 0 0 0

let () =
  Printf.printf "==== SWRR argmax-c win-frequency + Δ max c sweep ====\n";
  Printf.printf "Filter: max_stake_third (3*max ≤ S0).\n";
  Printf.printf "S0 ∈ [%d, %d], D ∈ [%d, %d], max_ticks=%d.\n\n"
    s0_min s0_max d_min d_max max_ticks;

  let total_ticks = ref 0 in
  let total_argmax_wins = ref 0 in
  let max_gap_observed = ref 0 in
  let max_gap_loc = ref (0, "", []) in
  let max_phi_observed = ref Z.zero in
  let total_drops = ref Z.zero in
  let total_grows = ref Z.zero in
  let total_dec = ref 0 in
  let total_stay = ref 0 in
  let total_inc = ref 0 in
  let scenarios = ref 0 in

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
                incr scenarios;
                let stake_assoc =
                  List.mapi (fun i s -> (i, Z.of_int s)) stakes
                in
                let order = make_order ~kind ~stakes:stake_assoc in
                let s = run_scenario ~kind ~order s0 stakes in
                total_ticks := !total_ticks + s.total_ticks;
                total_argmax_wins := !total_argmax_wins + s.argmax_c_wins;
                if s.max_gap > !max_gap_observed then begin
                  max_gap_observed := s.max_gap;
                  max_gap_loc := (s0, kind_name kind, stakes)
                end;
                if Z.compare s.max_phi !max_phi_observed > 0 then
                  max_phi_observed := s.max_phi;
                total_drops := Z.add !total_drops s.total_drops_when_argmax_wins;
                total_grows := Z.add !total_grows s.total_grows_when_argmax_loses;
                total_dec := !total_dec + s.ticks_max_c_decreased;
                total_stay := !total_stay + s.ticks_max_c_stayed;
                total_inc := !total_inc + s.ticks_max_c_increased)
              comps
          end
        done
      done)
    all_kinds;

  let argmax_rate =
    float_of_int !total_argmax_wins /. float_of_int !total_ticks
  in
  let dec_rate = float_of_int !total_dec /. float_of_int !total_ticks in
  let stay_rate = float_of_int !total_stay /. float_of_int !total_ticks in
  let inc_rate = float_of_int !total_inc /. float_of_int !total_ticks in
  let avg_drop_when_argmax_wins =
    if !total_argmax_wins > 0 then
      Z.to_float !total_drops /. float_of_int !total_argmax_wins
    else 0.0
  in
  let losses = !total_ticks - !total_argmax_wins in
  let avg_grow_when_argmax_loses =
    if losses > 0 then
      Z.to_float !total_grows /. float_of_int losses
    else 0.0
  in
  Printf.printf "Total scenarios: %d\n" !scenarios;
  Printf.printf "Total ticks: %d\n\n" !total_ticks;
  Printf.printf "argmax-c-wins:    %d (rate %.4f)\n" !total_argmax_wins argmax_rate;
  Printf.printf "argmax-c-losses:  %d (rate %.4f)\n\n" losses (1.0 -. argmax_rate);
  Printf.printf "Max gap argmax-c-wins: %d ticks\n" !max_gap_observed;
  let s0_g, ord_g, stakes_g = !max_gap_loc in
  Printf.printf "  Realised at: S0=%d, order=%s, stakes=[%s]\n\n"
    s0_g ord_g (String.concat ";" (List.map string_of_int stakes_g));
  Printf.printf "Δ max c per tick:\n";
  Printf.printf "  decreased: %.4f, stayed: %.4f, increased: %.4f\n"
    dec_rate stay_rate inc_rate;
  Printf.printf "  Avg |Δ max c| when argmax-c-wins: %.2f\n"
    avg_drop_when_argmax_wins;
  Printf.printf "  Avg |Δ max c| when argmax-c-loses (positive): %.2f\n\n"
    avg_grow_when_argmax_loses;
  Printf.printf "Max Φ_A observed: %s\n" (Z.to_string !max_phi_observed);

  Printf.printf "\nInterpretation:\n";
  if argmax_rate >= 0.5 then
    Printf.printf "  ✅ argmax c wins ≥ 50%% of ticks → strong frequency bound.\n"
  else if argmax_rate >= 0.3 then
    Printf.printf "  ✅ argmax c wins ≥ 30%% of ticks → moderate frequency bound.\n"
  else
    Printf.printf "  ⚠ argmax c wins < 30%% of ticks → frequency mechanism weak.\n"
