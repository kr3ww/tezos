(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Dynamical-attack probe (cont. 69): candidate amortized potential

      Phi(st) = sum_d max(p_d, 0)   where p_d = c_d + s_d   (positive priorities)

    Paper analysis of one tick (winner = argmax p_d; winner c -= S0; all c += s_d):
      losers   p'_d = p_d + s_d   (positive part rises by <= s_d)
      winner   p'_w = P1 - S0 + s_w
    => Delta Phi <= (S0 - s_w) + (P1 - S0 + s_w)_+ - P1
       * if P1 >= S0 - s_w  : Delta Phi <= 0          (NON-INCREASING)
       * if P1 <  S0 - s_w  : Delta Phi <  S0 - s_w - P1  (can grow, but then
                              every p_d <= P1 < S0 < 2*S0, so target is trivially
                              satisfied in this regime).

    Since max_d p_d <= Phi, IF Phi stays < 2*S0 on reachable states then
    max p < 2*S0, i.e. credit_upper_bound + at_most_one_near2S0 both hold.

    This screen measures, adversarially over D, S0, distribution shape and all
    5 tie-break orders, from clean genesis:
      - PHI_CEIL    = max over reachable states of Phi/S0
      - PHI_LO_CEIL = max of Phi/S0 over states with P1 < S0  (the growth regime;
                      this is the value that actually caps the trajectory)
      - MONO_VIOL   = #ticks where P1 >= S0 yet Phi strictly INCREASED
                      (must be 0 if the paper monotonicity claim is right)
      - P1_CEIL     = max p/S0  (the actual quantity we want < 2)
      - near-count  = max #{d : p_d >= 2*S0}                                    *)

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

let kind_name = function
  | LexLT -> "lex<"
  | LexGT -> "lex>"
  | StakeFirstSmallerThenId -> "stk<,id<"
  | StakeFirstLargerThenId -> "stk>,id<"
  | Proto -> "proto"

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

let neg = Z.of_int min_int

(* Phi = sum_d max(p_d,0); also p1 (= max priority) and near-count. *)
let measure st two_s0_z =
  let phi = ref Z.zero and p1 = ref neg and near = ref 0 in
  List.iter
    (fun d ->
      let p = Z.add d.d_credit d.d_stake in
      if Z.geq p two_s0_z then incr near;
      if Z.gt p Z.zero then phi := Z.add !phi p;
      if Z.gt p !p1 then p1 := p)
    st;
  (!phi, !p1, !near)

type traj = {
  phi_ceil : Z.t;
  phi_lo_ceil : Z.t; (* max phi over states with p1 < S0 *)
  p1_ceil : Z.t;
  max_near : int;
  mono_viol : int; (* ticks with p1 >= S0 but phi increased *)
}

let run_scenario ~kind ~order ~max_ticks s0 stakes =
  let s0_z = Z.of_int s0 in
  let two_s0_z = Z.mul (Z.of_int 2) s0_z in
  let st0 =
    let st = init_state stakes in
    match kind with Proto -> List.rev st | _ -> st
  in
  let do_tick st =
    match kind with Proto -> proto_tick st s0_z | _ -> SwrrModelZ.tick order st
  in
  let rec loop n st acc =
    let phi, p1, near = measure st two_s0_z in
    let acc =
      {
        phi_ceil = Z.max acc.phi_ceil phi;
        phi_lo_ceil =
          (if Z.lt p1 s0_z then Z.max acc.phi_lo_ceil phi else acc.phi_lo_ceil);
        p1_ceil = Z.max acc.p1_ceil p1;
        max_near = max acc.max_near near;
        mono_viol = acc.mono_viol;
      }
    in
    if n >= max_ticks then acc
    else
      match do_tick st with
      | None -> acc
      | Some (_, st') ->
          let phi', _, _ = measure st' two_s0_z in
          (* monotonicity check: P1 >= S0 (dangerous regime) => phi must not grow *)
          let acc =
            if Z.geq p1 s0_z && Z.gt phi' phi then
              {acc with mono_viol = acc.mono_viol + 1}
            else acc
          in
          loop (n + 1) st' acc
  in
  loop 0 st0
    {
      phi_ceil = Z.zero;
      phi_lo_ceil = Z.zero;
      p1_ceil = neg;
      max_near = 0;
      mono_viol = 0;
    }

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

let ratio z s0 = Z.to_float z /. float_of_int s0

(* Adversarial: vary D widely, S0 over a wide (incl. large) range, many
   multisets, all orders.  Report worst over everything per D. *)
let d_values = [3; 4; 5; 6; 7; 8; 10; 12; 16; 20; 28; 40; 60]
let s0_factors = [4; 6; 10] (* S0 = factor * D, several densities *)
let samples_per_cell = 250
let max_ticks = 2000

let () =
  Random.init 20260529;
  Printf.printf "==== SWRR Phi = sum_d (c_d+s_d)_+ potential screen (cont.69) ====\n\n";
  Printf.printf
    "  %d multisets/cell, S0 in {%s}*D, max_ticks=%d, all 5 orders, 3*s<=S0\n\n"
    samples_per_cell
    (String.concat "," (List.map string_of_int s0_factors))
    max_ticks;
  Printf.printf
    "   D | worst near | max P1/S0 | PHI_CEIL/S0 | PHI_LO_CEIL/S0 | MONO_VIOL | (ord)\n";
  Printf.printf
    "  --------------------------------------------------------------------------------\n";
  let g_mono = ref 0 and g_near = ref 0 and g_phi = ref 0.0 and g_p1 = ref 0.0 in
  List.iter
    (fun d ->
      let w_near = ref 0
      and w_p1 = ref neg
      and w_phi = ref Z.zero
      and w_philo = ref Z.zero
      and w_mono = ref 0
      and w_phi_r = ref 0.0
      and w_philo_r = ref 0.0
      and w_p1_r = ref 0.0
      and w_ord = ref "-" in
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
                    if t.max_near > !w_near then w_near := t.max_near;
                    w_mono := !w_mono + t.mono_viol;
                    if ratio t.p1_ceil s0 > !w_p1_r then begin
                      w_p1 := t.p1_ceil;
                      w_p1_r := ratio t.p1_ceil s0
                    end;
                    if ratio t.phi_ceil s0 > !w_phi_r then begin
                      w_phi := t.phi_ceil;
                      w_phi_r := ratio t.phi_ceil s0;
                      w_ord := kind_name kind
                    end;
                    if ratio t.phi_lo_ceil s0 > !w_philo_r then begin
                      w_philo := t.phi_lo_ceil;
                      w_philo_r := ratio t.phi_lo_ceil s0
                    end
              done)
            all_kinds)
        s0_factors;
      ignore w_p1;
      ignore w_phi;
      ignore w_philo;
      g_mono := !g_mono + !w_mono;
      if !w_near > !g_near then g_near := !w_near;
      if !w_phi_r > !g_phi then g_phi := !w_phi_r;
      if !w_p1_r > !g_p1 then g_p1 := !w_p1_r;
      Printf.printf
        "  %3d |     %2d     |  %.4f   |   %.4f    |    %.4f      |   %5d   | %s\n"
        d !w_near !w_p1_r !w_phi_r !w_philo_r !w_mono !w_ord)
    d_values;
  Printf.printf "\n==== GLOBAL ====\n";
  Printf.printf "  worst near-count            : %d  (>=2 would be a CE)\n" !g_near;
  Printf.printf "  max P1/S0  (target < 2)     : %.4f\n" !g_p1;
  Printf.printf "  max PHI/S0                  : %.4f\n" !g_phi;
  Printf.printf "  total monotonicity viol.    : %d  (must be 0)\n" !g_mono;
  Printf.printf
    "\nReading: MONO_VIOL=0 confirms Phi is non-increasing once P1>=S0.\n\
    \         If PHI_CEIL/S0 < 2 (esp. PHI_LO_CEIL), Phi<2*S0 is a candidate\n\
    \         uniform-D invariant => max p < 2*S0 => credit_upper_bound.\n"
