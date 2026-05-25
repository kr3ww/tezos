(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Differential-pairs invariant sweep.

    Tests the candidate invariant
      ∀ k ≤ n, ∀ d_1 d_2 ∈ st_k distinct,
        |c_{d_1}(k) - c_{d_2}(k)| ≤ K · min(s_{d_1}, s_{d_2})
    for the smallest K that holds across all swept configurations and all
    steps from clean genesis.

    If K is bounded by a small integer (2, 3, 4), this is a candidate
    invariant that could be preserved by tick and used to close the
    (α, α) case-A residual under [max_stake_third_bound].  Verification
    of K-preservation is a follow-up Rocq proof.

    Output: the max ratio observed across the sweep, plus the
    configuration / step / pair that realises it. *)

open SwrrModel

let s0_min = 30
let s0_max = 70
let d_min = 4
let d_max = 8
let max_ticks = 400

type order_kind =
  | LexLT
  | StakeFirstLargerThenId
  | Proto

let make_order ~kind ~(stakes : (delegate * Z.t) list) :
    delegate -> delegate -> bool =
  let stake_of d =
    try List.assoc d stakes with Not_found -> Z.zero
  in
  match kind with
  | LexLT -> ( < )
  | StakeFirstLargerThenId ->
      fun a b ->
        let cmp = Z.compare (stake_of a) (stake_of b) in
        if cmp <> 0 then cmp > 0 else a < b
  | Proto -> fun _ _ -> false

let kind_name = function
  | LexLT -> "lex<"
  | StakeFirstLargerThenId -> "stake>,id<"
  | Proto -> "proto-style"

let all_kinds = [LexLT; StakeFirstLargerThenId; Proto]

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

(** Compute max |c_1 - c_2| / min(s_1, s_2) over all distinct pairs in [st].
    Returns (ratio_numerator, ratio_denominator, (id_1, id_2)). *)
let max_pair_ratio (st : delegate_state list) :
    Z.t * Z.t * (int * int) =
  let best = ref (Z.zero, Z.one, (-1, -1)) in
  let rec outer = function
    | [] -> ()
    | d_1 :: rest ->
        List.iter
          (fun d_2 ->
            let s_min = Z.min d_1.d_stake d_2.d_stake in
            if Z.gt s_min Z.zero then begin
              let diff = Z.abs (Z.sub d_1.d_credit d_2.d_credit) in
              let cur_num, cur_den, _ = !best in
              (* Compare diff/s_min vs cur_num/cur_den: diff * cur_den vs
                 cur_num * s_min *)
              if Z.gt (Z.mul diff cur_den) (Z.mul cur_num s_min) then
                best := (diff, s_min, (d_1.d_id, d_2.d_id))
            end)
          rest;
        outer rest
  in
  outer st;
  !best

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
  let rec loop n st max_num max_den max_loc =
    if n > max_ticks then (max_num, max_den, max_loc, n)
    else
      let num, den, loc = max_pair_ratio st in
      let new_num, new_den, new_loc =
        if Z.gt (Z.mul num max_den) (Z.mul max_num den) then
          (num, den, (n, fst loc, snd loc))
        else (max_num, max_den, max_loc)
      in
      match do_tick st with
      | None -> (new_num, new_den, new_loc, n)
      | Some (_, st') -> loop (n + 1) st' new_num new_den new_loc
  in
  loop 0 st0 Z.zero Z.one (0, -1, -1)

(* Float ratio for output. *)
let ratio_float num den =
  if Z.equal den Z.zero then 0.0
  else Q.to_float (Q.make num den)

let () =
  Printf.printf "==== SWRR differential-pairs invariant sweep ====\n";
  Printf.printf "Test: ∀ k, ∀ pair (d_1, d_2), |c_1 - c_2| / min(s_1, s_2) ≤ K?\n";
  Printf.printf "S0 ∈ [%d, %d], D ∈ [%d, %d], max_ticks=%d\n"
    s0_min s0_max d_min d_max max_ticks;
  Printf.printf "Filter: 3*max(stakes) ≤ S0 (max_stake_third_bound)\n";
  Printf.printf "Testing %d tie-break orders.\n\n" (List.length all_kinds);

  let global_max_num = ref Z.zero in
  let global_max_den = ref Z.one in
  let global_loc = ref (0, "", [], -1, -1, -1) in
  let total_scenarios = ref 0 in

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
                incr total_scenarios;
                let stake_assoc =
                  List.mapi (fun i s -> (i, Z.of_int s)) stakes
                in
                let order = make_order ~kind ~stakes:stake_assoc in
                let num, den, (step, id_a, id_b), _ =
                  run_scenario ~kind ~order s0 stakes
                in
                if Z.gt (Z.mul num !global_max_den)
                     (Z.mul !global_max_num den) then begin
                  global_max_num := num;
                  global_max_den := den;
                  global_loc :=
                    (s0, kind_name kind, stakes, step, id_a, id_b)
                end)
              comps
          end
        done
      done)
    all_kinds;

  let s0, ord, stakes, step, id_a, id_b = !global_loc in
  Printf.printf "Total scenarios swept: %d\n" !total_scenarios;
  Printf.printf "Global max ratio |c_1 - c_2| / min(s_1, s_2):\n";
  Printf.printf "  Value: %s/%s ≈ %.4f\n"
    (Z.to_string !global_max_num)
    (Z.to_string !global_max_den)
    (ratio_float !global_max_num !global_max_den);
  Printf.printf "  Realised at: S0=%d, order=%s, stakes=[%s], step=%d, pair=(d_%d, d_%d)\n"
    s0 ord
    (String.concat ";" (List.map string_of_int stakes))
    step id_a id_b;
  Printf.printf "\n";
  let k_ceil = Z.div (Z.add (Z.mul !global_max_num (Z.of_int 1))
                         (Z.sub !global_max_den Z.one)) !global_max_den in
  Printf.printf "Smallest integer K such that ∀ runs, |c_1 - c_2| ≤ K · min(s_1, s_2):\n";
  Printf.printf "  K = %s\n" (Z.to_string k_ceil);
  if Z.leq k_ceil (Z.of_int 4) then
    Printf.printf "RESULT: ✅ K ≤ 4 — candidate invariant for the differential-pairs approach.\n"
  else
    Printf.printf "RESULT: ⚠ K = %s — too loose to be useful as an invariant.\n"
      (Z.to_string k_ceil)
