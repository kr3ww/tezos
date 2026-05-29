(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** cont. 73 — THE decisive measurement: does A^{(2)}/S0 (second-highest
    priority) also approach 2 as g -> infinity, or plateau below 2?

    at_most_one_near2S0 (the spec's sole Hypothesis) <=> A^{(2)} < 2*S0.
    near2s0_hunt showed A^{(1)} -> 2 (peaking at SMALL a, a/g ~ 0.03) while
    A^{(2)} ~ 1.63 and climbing.  At small a, D = 3 + a is small, so large g is
    cheap.  This sweeps g up to 65536 with a small-a band, reporting sup A1/S0
    and sup A2/S0, and flags any breach (#(c+s>=2S0) >= 2).

    If sup A2/S0 -> 2 : the Hypothesis is knife-edge (and may breach at finite
      integer configs) -- the real obligation is as hard as the <1 sharpening.
    If sup A2/S0 plateaus < 2 : the Hypothesis holds with a uniform margin
      (only ONE delegate ever spikes near 2*S0) -- a per-tick at_most_one is
      genuinely true with slack, and the winner-branch-free threshold-2
      reduction (A^{(1)} < 3, trivially free) leaves a tractable A^{(2)} bound.

    Build via the ocamlfind recipe in dune. *)

open SwrrModel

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
          Some
            ( best.d_id,
              {best with d_credit = Z.sub best.d_credit total_stake_z}
              :: updated )

let init_state stakes =
  List.mapi
    (fun i s -> mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero)
    stakes

let neg = Z.of_int min_int

(* returns (max_a1_num, max_a2_num, max_near2S0) *)
let run ~max_ticks ~(stakes : int list) =
  let s0 = List.fold_left ( + ) 0 stakes in
  let s0z = Z.of_int s0 in
  let twoz = Z.mul (Z.of_int 2) s0z in
  let st0 = List.rev (init_state stakes) in
  let rec loop n st (ma1, ma2, mn2) =
    let p1 = ref neg and p2 = ref neg and n2 = ref 0 in
    List.iter
      (fun d ->
        let p = Z.add d.d_credit d.d_stake in
        if Z.geq p twoz then incr n2 ;
        if Z.gt p !p1 then (p2 := !p1 ; p1 := p) else if Z.gt p !p2 then p2 := p)
      st ;
    let acc = (Z.max ma1 !p1, Z.max ma2 !p2, max mn2 !n2) in
    if n >= max_ticks then acc
    else match proto_tick st s0z with None -> acc | Some (_, st') -> loop (n + 1) st' acc
  in
  loop 0 st0 (neg, neg, 0)

(* sup over a small-a band [0, a_hi] for fixed g (b=3 cap-binding) *)
let sup_small_a ~g ~a_hi =
  let b1 = ref 0.0 and b2 = ref 0.0 and n2 = ref 0 in
  for a = 0 to a_hi do
    let s0 = (3 * g) + a in
    let stakes = List.init a (fun _ -> 1) @ [g; g; g] in
    let max_ticks = (5 * s0 / 2) + 1000 in
    let ma1, ma2, m2 = run ~max_ticks ~stakes in
    let r1 = Z.to_float ma1 /. float_of_int s0 in
    let r2 = Z.to_float ma2 /. float_of_int s0 in
    if r1 > !b1 then b1 := r1 ;
    if r2 > !b2 then b2 := r2 ;
    n2 := max !n2 m2
  done ;
  (!b1, !b2, !n2)

let () =
  Printf.printf
    "==== cont.73 A^{(2)} asymptote (b=3 cap-binding, small-a band) ====\n\n" ;
  Printf.printf "       g       S0(a=0) | sup A1/S0   sup A2/S0 | max #(>=2S0)\n" ;
  Printf.printf "  %s\n" (String.make 58 '-') ;
  let gn2 = ref 0 in
  List.iter
    (fun g ->
      let a_hi = min 256 g in
      let r1, r2, m2 = sup_small_a ~g ~a_hi in
      gn2 := max !gn2 m2 ;
      Printf.printf "  %8d   %9d |  %.5f     %.5f |     %2d\n" g (3 * g) r1 r2 m2)
    [512; 1024; 2048; 4096; 8192; 16384; 32768; 65536] ;
  Printf.printf "\n" ;
  if !gn2 >= 2 then
    Printf.printf
      "  *** BREACH: A^{(2)} >= 2*S0 at some finite g -> at_most_one_near2S0 \
       FALSE. ***\n"
  else
    Printf.printf
      "  Read the sup A2/S0 column: converging to a constant < 2 (margin, \
       Hypothesis loosely true) vs creeping to 2 (knife-edge).\n"
