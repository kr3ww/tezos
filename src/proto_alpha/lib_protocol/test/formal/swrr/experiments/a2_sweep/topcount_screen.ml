(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Dynamical-attack probe (cont. 69): search for an O(1) inductive
    strengthening by counting how many delegates sit near the top.

    Sum-over-delegates potentials are all O(D) (phi_potential_screen).  An
    O(1) bound must be dominated by a FIXED number of top delegates.  So:
    over reachable states (clean genesis, adversarial), what is the MAX count
    of delegates with

       c_d        >= alpha * S0     for alpha in {0.5, 0.7, 1.0}
       c_d + s_d  >= beta  * S0     for beta  in {1.0, 1.3, 1.5}

    A threshold whose max-count is 1 (or a small constant uniform in D) is a
    candidate inductive invariant strictly stronger / cleaner than the O(D)
    counting facts.  Reported per D, worst over S0-density, distribution and
    all 5 tie-break orders. *)

open SwrrModel

type order_kind =
  | LexLT
  | LexGT
  | StakeFirstSmallerThenId
  | StakeFirstLargerThenId
  | Proto

let make_order ~kind ~(stakes : (delegate * Z.t) list) :
    delegate -> delegate -> bool =
  let stake_of d = try List.assoc d stakes with Not_found -> Z.zero in
  match kind with
  | LexLT -> ( < )
  | LexGT -> ( > )
  | StakeFirstSmallerThenId ->
      fun a b ->
        let cmp = Z.compare (stake_of a) (stake_of b) in
        if cmp <> 0 then cmp < 0 else a < b
  | StakeFirstLargerThenId ->
      fun a b ->
        let cmp = Z.compare (stake_of a) (stake_of b) in
        if cmp <> 0 then cmp > 0 else a < b
  | Proto -> fun _ _ -> false

let all_kinds =
  [LexLT; LexGT; StakeFirstSmallerThenId; StakeFirstLargerThenId; Proto]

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
    (fun i s -> mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero)
    stakes

(* thresholds, as numerator/denominator over S0 to stay in integers *)
let c_alphas = [(1, 2); (7, 10); (1, 1)] (* 0.5, 0.7, 1.0 *)
let p_betas = [(1, 1); (13, 10); (3, 2)] (* 1.0, 1.3, 1.5 *)

let count_ge st s0_z (num, den) ~prio =
  (* #{d : value_d * den >= num * S0} *)
  let thr = Z.mul (Z.of_int num) s0_z in
  List.fold_left
    (fun acc d ->
      let v = if prio then Z.add d.d_credit d.d_stake else d.d_credit in
      if Z.geq (Z.mul (Z.of_int den) v) thr then acc + 1 else acc)
    0 st

type traj = {c_counts : int array; p_counts : int array}

let run_scenario ~kind ~order ~max_ticks s0 stakes =
  let s0_z = Z.of_int s0 in
  let st0 =
    let st = init_state stakes in
    match kind with Proto -> List.rev st | _ -> st
  in
  let do_tick st =
    match kind with Proto -> proto_tick st s0_z | _ -> SwrrModelZ.tick order st
  in
  let nc = List.length c_alphas and np = List.length p_betas in
  let acc = {c_counts = Array.make nc 0; p_counts = Array.make np 0} in
  let upd st =
    List.iteri
      (fun i a -> acc.c_counts.(i) <- max acc.c_counts.(i) (count_ge st s0_z a ~prio:false))
      c_alphas;
    List.iteri
      (fun i b -> acc.p_counts.(i) <- max acc.p_counts.(i) (count_ge st s0_z b ~prio:true))
      p_betas
  in
  let rec loop n st =
    upd st;
    if n >= max_ticks then ()
    else match do_tick st with None -> () | Some (_, st') -> loop (n + 1) st'
  in
  loop 0 st0;
  acc

let sample_stakes ~d ~s0 =
  let cap = s0 / 3 in
  if cap < 1 || d > s0 || d * cap < s0 then None
  else begin
    let arr = Array.make d 1 in
    let remaining = ref (s0 - d) in
    let guard = ref 0 in
    while !remaining > 0 && !guard < 1_000_000 do
      let i = Random.int d in
      if arr.(i) < cap then begin
        arr.(i) <- arr.(i) + 1;
        decr remaining
      end;
      incr guard
    done;
    if !remaining = 0 then Some (Array.to_list arr) else None
  end

let d_values = [3; 4; 5; 6; 7; 8; 10; 12; 16; 20; 28; 40; 60]
let s0_factors = [4; 6; 10]
let samples_per_cell = 250
let max_ticks = 2000

let () =
  Random.init 20260529;
  Printf.printf "==== SWRR top-count screen — search for O(1) inductive strengthening (cont.69) ====\n\n";
  Printf.printf "  max count of delegates with c>=a*S0 / (c+s)>=b*S0 over reachable states\n";
  Printf.printf "  %d multisets/cell, S0 in {4,6,10}*D, max_ticks=%d, all 5 orders\n\n" samples_per_cell max_ticks;
  Printf.printf "        |   #(c>=.5) #(c>=.7) #(c>=1.) | #(p>=1.) #(p>=1.3) #(p>=1.5)\n";
  Printf.printf "    D   |------------------------------+------------------------------\n";
  let gc = Array.make (List.length c_alphas) 0
  and gp = Array.make (List.length p_betas) 0 in
  List.iter
    (fun d ->
      let wc = Array.make (List.length c_alphas) 0
      and wp = Array.make (List.length p_betas) 0 in
      List.iter
        (fun factor ->
          let s0 = factor * d in
          List.iter
            (fun kind ->
              for _ = 1 to samples_per_cell do
                match sample_stakes ~d ~s0 with
                | None -> ()
                | Some stakes ->
                    let assoc = List.mapi (fun i s -> (i, Z.of_int s)) stakes in
                    let order = make_order ~kind ~stakes:assoc in
                    let t = run_scenario ~kind ~order ~max_ticks s0 stakes in
                    Array.iteri (fun i v -> wc.(i) <- max wc.(i) v) t.c_counts;
                    Array.iteri (fun i v -> wp.(i) <- max wp.(i) v) t.p_counts
              done)
            all_kinds)
        s0_factors;
      Array.iteri (fun i v -> gc.(i) <- max gc.(i) v) wc;
      Array.iteri (fun i v -> gp.(i) <- max gp.(i) v) wp;
      Printf.printf "   %3d  |    %3d      %3d      %3d   |    %3d      %3d      %3d\n"
        d wc.(0) wc.(1) wc.(2) wp.(0) wp.(1) wp.(2))
    d_values;
  Printf.printf "\n==== GLOBAL MAX COUNTS ====\n";
  Printf.printf "  c>=0.5S0: %d   c>=0.7S0: %d   c>=1.0S0: %d\n" gc.(0) gc.(1) gc.(2);
  Printf.printf "  p>=1.0S0: %d   p>=1.3S0: %d   p>=1.5S0: %d\n" gp.(0) gp.(1) gp.(2);
  Printf.printf "\n  A column that is uniformly 1 (or small const indep of D) is a\n";
  Printf.printf "  candidate inductive strengthening with O(1) top-mass.\n"
