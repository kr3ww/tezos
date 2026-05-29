(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Dynamical-attack probe (cont. 69): is any candidate strengthening
    STATICALLY INDUCTIVE (preserved by one tick on ALL type-valid states,
    not just reachable ones)?

    A statically-inductive J that implies at_most_one_near2S0 would discharge
    the Hypothesis WITHOUT a reachability argument (a Rocq induction on ticks).
    CE2 already showed `at_most_one_near2S0` itself is NOT statically inductive
    under even the full stride invariant.  This tests TIGHTER candidates:

      J1 : #(c_d >= S0) <= 1
      J2 : max_d (c_d + s_d) < 1.5*S0       (margin over the 1.3 empirical ceil)
      J3 : #(c_d + s_d >= 2*S0) <= 1        (= at_most_one_near2S0; control)

    Method: generate RANDOM type-valid states — NOT from clean genesis — with
      * D in [3,12], S0 moderate, max_stake_third (3*s <= S0),
      * Sum c = 0  (conservation; structurally forced),
      * each c_d in (-S0, 2*S0)  (the proven/target credit window),
      * satisfying J,
    then apply one proto-style tick and check whether J still holds.  Report
    any J-state that steps to a not-J state (a static-inductiveness CE).

    If J1 or J2 survives a large adversarial search with 0 CEs, it is a strong
    candidate for an axiom-free Rocq induction.  If it produces CEs, J is (like
    everything of stride strength) reachability-bound -> confirms the §6
    consolidation fallback. *)

open SwrrModel

(* lowest-id-wins proto tick (the adversarial worst-case order from the
   ceiling screen). *)
let proto_tick (state : delegate_state list) (s0 : Z.t) :
    delegate_state list option =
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
          Some ({best with d_credit = Z.sub best.d_credit s0} :: updated)

(* candidate invariants *)
let count_c_ge st s0_z =
  List.fold_left (fun a d -> if Z.geq d.d_credit s0_z then a + 1 else a) 0 st

let max_p st =
  List.fold_left (fun m d -> Z.max m (Z.add d.d_credit d.d_stake)) (Z.of_int min_int) st

let j1 st s0_z = count_c_ge st s0_z <= 1
let j2 st s0_z = Z.lt (Z.mul (Z.of_int 2) (max_p st)) (Z.mul (Z.of_int 3) s0_z) (* max_p < 1.5 S0 *)
let j3 st s0_z =
  let two = Z.mul (Z.of_int 2) s0_z in
  List.fold_left (fun a d -> if Z.geq (Z.add d.d_credit d.d_stake) two then a + 1 else a) 0 st <= 1

(* random type-valid state: stakes under max_stake_third, credits in
   (-S0, 2S0) with Sum c = 0. *)
let rand_stakes ~d ~s0 =
  let cap = s0 / 3 in
  if cap < 1 || d > s0 || d * cap < s0 then None
  else begin
    let arr = Array.make d 1 in
    let remaining = ref (s0 - d) in
    let guard = ref 0 in
    while !remaining > 0 && !guard < 1_000_000 do
      let i = Random.int d in
      if arr.(i) < cap then (arr.(i) <- arr.(i) + 1; decr remaining);
      incr guard
    done;
    if !remaining = 0 then Some arr else None
  end

(* random integer credits in (-S0, 2S0) summing to 0.  Start at 0, do random
   +/- unit walks keeping each in range, which (with bias) explores the window;
   then force exact zero-sum by adjusting. *)
let rand_credits ~d ~s0 =
  let lo = -s0 + 1 and hi = 2 * s0 - 1 in
  let c = Array.make d 0 in
  (* random within range *)
  for i = 0 to d - 1 do
    c.(i) <- lo + Random.int (hi - lo + 1)
  done;
  (* fix sum to 0 by repeatedly nudging a random index toward closing the gap,
     staying in range *)
  let sum () = Array.fold_left ( + ) 0 c in
  let guard = ref 0 in
  while sum () <> 0 && !guard < 200_000 do
    let s = sum () in
    let i = Random.int d in
    if s > 0 && c.(i) > lo then c.(i) <- c.(i) - 1
    else if s < 0 && c.(i) < hi then c.(i) <- c.(i) + 1;
    incr guard
  done;
  if sum () = 0 then Some c else None

let mk d stakes credits =
  Array.to_list
    (Array.init d (fun i ->
         mk_delegate_state ~id:i ~stake:(Z.of_int stakes.(i))
           ~credit:(Z.of_int credits.(i))))

let () =
  Random.init 20260529;
  Printf.printf "==== SWRR static-inductiveness screen (cont.69) ====\n\n";
  let d_values = [3; 4; 5; 6; 7; 8; 10; 12] in
  let s0_values = [12; 18; 24; 30; 60] in
  let trials = 200_000 in
  let ce = [| 0; 0; 0 |] in
  let tested = [| 0; 0; 0 |] in
  let ex = Array.make 3 "" in
  List.iter
    (fun d ->
      List.iter
        (fun s0 ->
          let s0_z = Z.of_int s0 in
          match rand_stakes ~d ~s0 with
          | None -> ()
          | Some stakes ->
              for _ = 1 to trials / (8 * 5) do
                match rand_credits ~d ~s0 with
                | None -> ()
                | Some credits -> (
                    let st = mk d stakes credits in
                    let checks = [| j1; j2; j3 |] in
                    match proto_tick st s0_z with
                    | None -> ()
                    | Some st' ->
                        Array.iteri
                          (fun i j ->
                            if j st s0_z then begin
                              tested.(i) <- tested.(i) + 1;
                              if not (j st' s0_z) then begin
                                ce.(i) <- ce.(i) + 1;
                                if ex.(i) = "" then
                                  ex.(i) <-
                                    Printf.sprintf "D=%d S0=%d stakes=[%s] credits=[%s]"
                                      d s0
                                      (String.concat ";" (Array.to_list (Array.map string_of_int stakes)))
                                      (String.concat ";" (Array.to_list (Array.map string_of_int credits)))
                              end
                            end)
                          checks)
              done)
        s0_values)
    d_values;
  let names = [| "J1: #(c>=S0)<=1        "; "J2: max(c+s)<1.5*S0    "; "J3: at_most_one_near2S0" |] in
  Array.iteri
    (fun i nm ->
      Printf.printf "  %s : %d / %d  J-states stepped to NOT-J  %s\n"
        nm ce.(i) tested.(i)
        (if ce.(i) = 0 then "<-- statically inductive (candidate!)" else ""))
    names;
  Printf.printf "\n  first CE per invariant:\n";
  Array.iteri (fun i e -> if e <> "" then Printf.printf "   [%d] %s\n" i e) ex;
  Printf.printf
    "\n  0 CEs over a large adversarial type-valid search => strong candidate\n\
    \  for axiom-free Rocq induction (J inductive => J implies goal => done).\n"
