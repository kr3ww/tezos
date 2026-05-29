(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** cont. 73 — asymptotic probe of the proto (c+s)/S0 ceiling toward 2.

    The max-hunt put A^{(1)} = (c+s)/S0 at 1.835 on the box edge.  Does the
    structured family's ceiling converge to a constant < 2 (real obligation
    safe with margin) or creep to 2 (knife-edge at the REAL 2*S0 threshold)?
    Two regimes:

      F1 cap-binding:   b=3 big at weight -> 1/3, a tiny absorbers; g grows.
      F2 large-D:       b big delegates, g=cap, a tiny; b,a grow.

    For each row, sup over a fine a-sweep, with enough ticks (~3*S0) to reach
    the peak.  Build via the ocamlfind recipe in dune. *)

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

let run ~max_ticks ~(stakes : int list) =
  let s0 = List.fold_left ( + ) 0 stakes in
  let s0z = Z.of_int s0 in
  let st0 = List.rev (init_state stakes) in
  let rec loop n st (mc, ma1) =
    let mc = List.fold_left (fun b d -> Z.max b d.d_credit) mc st in
    let ma1 =
      List.fold_left (fun b d -> Z.max b (Z.add d.d_credit d.d_stake)) ma1 st
    in
    if n >= max_ticks then (mc, ma1)
    else
      match proto_tick st s0z with
      | None -> (mc, ma1)
      | Some (_, st') -> loop (n + 1) st' (mc, ma1)
  in
  (s0, loop 0 st0 (neg, neg))

(* sup over a fine a-sweep for fixed (b,g) *)
let sup_over_a ~b ~g ~a_max =
  let best_c = ref (neg, 0) and best_a1 = ref (neg, 0) in
  for a = 0 to a_max do
    let s0 = (b * g) + a in
    if 3 * g <= s0 then begin
      let stakes = List.init a (fun _ -> 1) @ List.init b (fun _ -> g) in
      let max_ticks = (3 * s0) + 2000 in
      let _, (mc, ma1) = run ~max_ticks ~stakes in
      let cc, _ = !best_c in
      if s0 > 0 && Z.gt (Z.mul mc (Z.of_int (let _, sa = !best_c in if sa = 0 then 1 else sa))) (Z.mul cc (Z.of_int s0))
      then best_c := (mc, s0) ;
      let ca, _ = !best_a1 in
      if s0 > 0 && Z.gt (Z.mul ma1 (Z.of_int (let _, sa = !best_a1 in if sa = 0 then 1 else sa))) (Z.mul ca (Z.of_int s0))
      then best_a1 := (ma1, s0)
    end
  done ;
  let cc, sc = !best_c and ca, sa = !best_a1 in
  ( (if sc = 0 then 0. else Z.to_float cc /. float_of_int sc),
    if sa = 0 then 0. else Z.to_float ca /. float_of_int sa )

let () =
  Printf.printf "==== cont.73 asymptotic probe: does (c+s)/S0 creep to 2? ====\n\n" ;
  Printf.printf "  -- F1 cap-binding (b=3, weight->1/3) --\n" ;
  Printf.printf "    g    | sup c/S0   sup A1/S0\n" ;
  List.iter
    (fun g ->
      let supc, supa1 = sup_over_a ~b:3 ~g ~a_max:(min (3 * g) 400) in
      Printf.printf "  %5d  |  %.4f     %.4f\n" g supc supa1)
    [16; 32; 64; 128; 256; 512] ;
  Printf.printf "\n  -- F2 large-D absorber (g=64, b grows) --\n" ;
  Printf.printf "    b    | sup c/S0   sup A1/S0\n" ;
  List.iter
    (fun b ->
      let supc, supa1 = sup_over_a ~b ~g:64 ~a_max:300 in
      Printf.printf "  %5d  |  %.4f     %.4f\n" b supc supa1)
    [3; 6; 12; 24; 48; 96] ;
  Printf.printf
    "\n\
     Reading: if both columns plateau at a constant < 2 as g/b grow, the REAL\n\
     obligation c < 2*S0 has a uniform margin.  If they creep toward 2, the\n\
     2*S0 threshold is itself knife-edge / potentially breachable.\n"
