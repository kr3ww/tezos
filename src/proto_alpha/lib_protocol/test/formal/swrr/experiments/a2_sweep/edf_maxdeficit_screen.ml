(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** cont. 73 — angle-4 LINCHPIN screen: is proto max-deficit an EDF schedule?

    The cont. 72 / DYNAMICAL_ATTACK.md angle-4 recasts the open obligation
    A^{(2)} < 1  (equivalently lower-quota  k_d(n) >= floor(n*w_d), i.e.
    L_d < 1) as a uniprocessor deadline-scheduling feasibility statement:

      delegate d's m-th win has deadline  ceil(m / w_d) = ceil(m*S0 / s_d);
      one win per slot; total obligations due by n is
      Sum_d floor(n*w_d) <= n  =  #slots  ==> critically loaded ==> feasible.

    EDF is optimal for critically-loaded uniprocessor (processor-demand:
    a missed deadline at delta forces > delta jobs of deadline <= delta into
    [0,delta), but Sum_d floor(delta*w_d) <= delta forbids that).  That clean
    COUNTING argument looks portable to Rocq.  BUT it certifies *EDF's*
    schedule.  The proto rule is max-deficit-with-move-to-front
    (winner = argmax (c_d + s_d) = argmax ((n+1)*s_d - k_d*S0)), which weights
    the deficit by s_d, whereas EDF picks argmin ceil((k_d+1)*S0/s_d), i.e.
    weights by 1/s_d.  These argmaxes are NOT identically the same ordering
    when stakes differ.

    DECISIVE QUESTION (sufficiency of the angle-4 import):
      Along the actual proto trajectory from clean genesis, is the proto
      winner ALWAYS a minimum-next-deadline delegate?

      * YES (proto ⊆ EDF choices)  ==> the processor-demand counting argument
        applies to the proto rule directly: a portable inductive proof of the
        lower quota is in reach.  BREAKTHROUGH signal.
      * NO (proto ever picks a strictly-later-deadline delegate)  ==> the proto
        is not an EDF schedule; importing EDF feasibility is INSUFFICIENT
        (sibling of CE2/CE3 on the EDF axis).  angle-4 does not directly close
        it; record the witness and fall back.

    We test this along the proto trajectory (the run that actually matters),
    and separately sanity-check that a pure-EDF run meets all deadlines
    (Liu-Layland on these instances) and that the proto run itself meets all
    deadlines (re-confirming the a2_one_s0 screen via the deadline formulation).

    Build via the ocamlfind recipe in dune (workspace dune build blocked by
    unrelated proto_025). *)

open SwrrModel

(* === Proto-style tick: move-to-front on win, first-in-list wins ties.
   Copied verbatim from a2_one_s0_screen.ml. === *)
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

(* Next-job deadline for a delegate of stake s having completed k wins:
   the (k+1)-th win has deadline ceil((k+1)*S0 / s). *)
let next_deadline ~s0z ~(s : Z.t) ~(k : int) =
  Z.cdiv (Z.mul (Z.of_int (k + 1)) s0z) s

(* === Result of one proto-trajectory analysis === *)
type result = {
  edf_divergences : int;  (** # slots where proto winner deadline > min *)
  worst_gap : int;  (** max (proto_winner_deadline - min_deadline) over slots *)
  proto_misses : int;  (** # lower-quota violations on the proto run *)
  max_l_num : Z.t;  (** max over trajectory of (max_d c_d), for max L = /S0 *)
  first_div : (int * Z.t * Z.t) option;
      (** (slot, proto_winner_deadline, min_deadline) of first divergence *)
}

let empty_result =
  {
    edf_divergences = 0;
    worst_gap = 0;
    proto_misses = 0;
    max_l_num = Z.of_int min_int;
    first_div = None;
  }

(* Run the proto (max-deficit move-to-front) trajectory; at each slot record
   whether the proto winner is a minimum-next-deadline delegate (EDF-valid),
   and whether the lower quota holds. *)
let analyse_proto ~max_ticks ~(stakes : int list) =
  let s0 = List.fold_left ( + ) 0 stakes in
  let s0z = Z.of_int s0 in
  let d = List.length stakes in
  let stake_arr = Array.of_list stakes in
  let k = Array.make d 0 in
  let st0 = List.rev (init_state stakes) in
  let rec loop n st acc =
    (* record max credit at this state (for max L) *)
    let acc =
      List.fold_left
        (fun a dl -> {a with max_l_num = Z.max a.max_l_num dl.d_credit})
        acc
        (List.map (fun dl -> dl) st)
    in
    (* lower-quota check at time n: for all i, n*s_i < (k_i+1)*S0 *)
    let acc =
      let miss = ref acc.proto_misses in
      Array.iteri
        (fun i s_i ->
          let lhs = Z.mul (Z.of_int n) (Z.of_int s_i) in
          let rhs = Z.mul (Z.of_int (k.(i) + 1)) s0z in
          if Z.geq lhs rhs then incr miss)
        stake_arr ;
      {acc with proto_misses = !miss}
    in
    if n >= max_ticks then acc
    else
      match proto_tick st s0z with
      | None -> acc
      | Some (winner_id, st') ->
          (* deadlines BEFORE applying the win *)
          let min_dl = ref (next_deadline ~s0z ~s:(Z.of_int stake_arr.(0)) ~k:k.(0)) in
          Array.iteri
            (fun i s_i ->
              let dl = next_deadline ~s0z ~s:(Z.of_int s_i) ~k:k.(i) in
              if Z.lt dl !min_dl then min_dl := dl)
            stake_arr ;
          let win_dl =
            next_deadline ~s0z ~s:(Z.of_int stake_arr.(winner_id))
              ~k:k.(winner_id)
          in
          let acc =
            if Z.gt win_dl !min_dl then
              let gap = Z.to_int (Z.sub win_dl !min_dl) in
              {
                acc with
                edf_divergences = acc.edf_divergences + 1;
                worst_gap = max acc.worst_gap gap;
                first_div =
                  (match acc.first_div with
                  | Some _ -> acc.first_div
                  | None -> Some (n, win_dl, !min_dl));
              }
            else acc
          in
          k.(winner_id) <- k.(winner_id) + 1 ;
          loop (n + 1) st' acc
  in
  let r = loop 0 st0 empty_result in
  (s0, r)

(* Pure-EDF trajectory feasibility sanity check: winner = argmin next-deadline
   (lowest-id tie-break), check lower quota holds throughout.  Should be 0
   misses (Liu-Layland for U=1). *)
let analyse_edf ~max_ticks ~(stakes : int list) =
  let s0 = List.fold_left ( + ) 0 stakes in
  let s0z = Z.of_int s0 in
  let d = List.length stakes in
  let stake_arr = Array.of_list stakes in
  let k = Array.make d 0 in
  let misses = ref 0 in
  for n = 0 to max_ticks do
    Array.iteri
      (fun i s_i ->
        let lhs = Z.mul (Z.of_int n) (Z.of_int s_i) in
        let rhs = Z.mul (Z.of_int (k.(i) + 1)) s0z in
        if Z.geq lhs rhs then incr misses)
      stake_arr ;
    (* pick min-deadline delegate, lowest id on tie *)
    let best = ref 0 in
    let best_dl = ref (next_deadline ~s0z ~s:(Z.of_int stake_arr.(0)) ~k:k.(0)) in
    Array.iteri
      (fun i s_i ->
        let dl = next_deadline ~s0z ~s:(Z.of_int s_i) ~k:k.(i) in
        if Z.lt dl !best_dl then (best := i ; best_dl := dl))
      stake_arr ;
    k.(!best) <- k.(!best) + 1
  done ;
  !misses

let ratio z s0 = Z.to_float z /. float_of_int s0

(* === random multiset under max_stake_third (3*s <= S0) === *)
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
        arr.(i) <- arr.(i) + 1 ;
        decr remaining
      end ;
      incr guard
    done ;
    if !remaining = 0 then Some (Array.to_list arr) else None
  end

let d_values = [4; 5; 6; 8; 10; 12; 16; 20; 24; 32; 40; 50; 60]

let avg_stake = 6

let samples_per_d = 600

let max_ticks = 2000

(* Phase A: random multisets, aggregate EDF-divergence + feasibility per D. *)
let run_phase_a () =
  Printf.printf
    "==== Phase A: proto-vs-EDF along proto trajectory (S0=%d*D, %d \
     multisets/D, max_ticks=%d, 3*s<=S0) ====\n\n"
    avg_stake samples_per_d max_ticks ;
  Printf.printf
    "    D     S0 | edf_div(slots)  worst_gap | proto_miss  edf_miss | maxL\n" ;
  Printf.printf "  %s\n" (String.make 70 '-') ;
  List.iter
    (fun d ->
      let s0 = avg_stake * d in
      let tot_div = ref 0
      and tot_gap = ref 0
      and tot_pmiss = ref 0
      and tot_emiss = ref 0
      and worst_l = ref (Z.of_int min_int)
      and n_samp = ref 0 in
      for _ = 1 to samples_per_d do
        match sample_stakes ~d ~s0 with
        | None -> ()
        | Some stakes ->
            incr n_samp ;
            let _, r = analyse_proto ~max_ticks ~stakes in
            let em = analyse_edf ~max_ticks ~stakes in
            tot_div := !tot_div + r.edf_divergences ;
            tot_gap := max !tot_gap r.worst_gap ;
            tot_pmiss := !tot_pmiss + r.proto_misses ;
            tot_emiss := !tot_emiss + em ;
            if Z.gt r.max_l_num !worst_l then worst_l := r.max_l_num
      done ;
      Printf.printf
        "  %3d %6d |   %8d      %6d  |  %7d   %7d | %.3f  (%d samples)\n"
        d s0 !tot_div !tot_gap !tot_pmiss !tot_emiss (ratio !worst_l s0)
        !n_samp)
    d_values ;
  Printf.printf "\n"

(* Phase B: tie-heavy configs — divergence most likely where move-to-front
   resolves c+s ties (exactly the regime that separates proto from lex<). *)
let tie_configs =
  [
    ("equal D=4", [1; 1; 1; 1]);
    ("equal D=6", [1; 1; 1; 1; 1; 1]);
    ("equal D=12", List.init 12 (fun _ -> 1));
    ("2-class D=6 (3x2,3x1)", [2; 2; 2; 1; 1; 1]);
    ("3-class D=9", [3; 3; 3; 2; 2; 2; 1; 1; 1]);
    ("CE-LEX D=6 (3x1,3x3)", [1; 1; 1; 3; 3; 3]);
    ("skew-cap D=4", [4; 4; 3; 1]);
    ("skew-cap D=6 (4,4,2,1,1,..)", [4; 4; 2; 1; 1]);
    ("two-spread D=7", [4; 4; 4; 4; 4; 4; 4]);
  ]

let run_phase_b () =
  Printf.printf
    "==== Phase B: tie-heavy / skewed configs (max_ticks=%d) ====\n\n"
    max_ticks ;
  Printf.printf
    "  %-28s   S0 | edf_div  worst_gap | proto_miss edf_miss | maxL | first_div\n"
    "config" ;
  Printf.printf "  %s\n" (String.make 96 '-') ;
  List.iter
    (fun (name, stakes) ->
      let s0, r = analyse_proto ~max_ticks ~stakes in
      let em = analyse_edf ~max_ticks ~stakes in
      let fd =
        match r.first_div with
        | None -> "-"
        | Some (slot, wd, md) ->
            Printf.sprintf "slot %d: win_dl=%s min_dl=%s" slot (Z.to_string wd)
              (Z.to_string md)
      in
      Printf.printf
        "  %-28s %4d |  %6d    %6d  |  %7d  %6d  |%.3f | %s\n"
        name s0 r.edf_divergences r.worst_gap r.proto_misses em
        (ratio r.max_l_num s0) fd)
    tie_configs ;
  Printf.printf "\n"

let () =
  Random.init 20260530 ;
  Printf.printf
    "==== SWRR cont.73 angle-4 linchpin: is proto max-deficit an EDF \
     schedule? ====\n\n" ;
  run_phase_b () ;
  run_phase_a () ;
  Printf.printf
    "Reading:\n\
    \  edf_div = 0 everywhere  ==> proto winner is ALWAYS a min-next-deadline\n\
    \     delegate ==> proto IS an EDF schedule ==> the processor-demand\n\
    \     counting argument (Sum floor(delta*w_d) <= delta) applies to the\n\
    \     proto rule directly: a PORTABLE inductive lower-quota proof is in\n\
    \     reach.  Investigate the Rocq port.\n\
    \  edf_div > 0  ==> proto picks a strictly-later-deadline delegate at\n\
    \     some slot ==> proto is NOT an EDF schedule ==> importing EDF\n\
    \     feasibility is INSUFFICIENT (EDF-axis sibling of CE2/CE3).  Record\n\
    \     the first_div witness; angle-4 does not directly close it.\n\
    \  proto_miss / edf_miss = 0 expected (re-confirms lower quota holds on\n\
    \     both runs via the deadline formulation).\n"
