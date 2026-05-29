(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** cont. 73 — does the cap-binding family's (c+s)/S0 ceiling reach/cross 2,
    and can TWO delegates be near 2*S0 at once (= at_most_one_near2S0 FALSE)?

    asymptotic_probe showed A^{(1)} creeping 1.57 -> 1.91 toward 2 (b=3,
    weight->1/3) as g grows.  This pins the asymptote: b=3, g up to 8192, a few
    absorber fractions a/g around the peak band, ~2.5*S0 ticks.  Reports per
    (g): sup A1/S0, max #(c+s>=2S0) (the at_most_one count), max #(c+s>=S0).

    Tractability: cost ~ ticks*D ~ (3g+a)^2; kept to single scenarios per
    (g, a-fraction) to stay well under a minute.  Build via ocamlfind. *)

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

(* second-highest priority (c+s) in a state *)
let second_priority st =
  let p1 = ref neg and p2 = ref neg in
  List.iter
    (fun d ->
      let p = Z.add d.d_credit d.d_stake in
      if Z.gt p !p1 then (p2 := !p1 ; p1 := p) else if Z.gt p !p2 then p2 := p)
    st ;
  !p2

(* returns (max_a1_num, max_a2_num, max_near2S0, max_nearS0) *)
let run ~max_ticks ~(stakes : int list) =
  let s0 = List.fold_left ( + ) 0 stakes in
  let s0z = Z.of_int s0 in
  let twoz = Z.mul (Z.of_int 2) s0z in
  let st0 = List.rev (init_state stakes) in
  let rec loop n st (ma1, ma2, mn2, mn1) =
    let n2, n1 =
      List.fold_left
        (fun (n2, n1) d ->
          let p = Z.add d.d_credit d.d_stake in
          ((if Z.geq p twoz then n2 + 1 else n2), if Z.geq p s0z then n1 + 1 else n1))
        (0, 0) st
    in
    let ma1 =
      List.fold_left (fun b d -> Z.max b (Z.add d.d_credit d.d_stake)) ma1 st
    in
    let ma2 = Z.max ma2 (second_priority st) in
    let acc = (ma1, ma2, max mn2 n2, max mn1 n1) in
    if n >= max_ticks then acc
    else match proto_tick st s0z with None -> acc | Some (_, st') -> loop (n + 1) st' acc
  in
  loop 0 st0 (neg, neg, 0, 0)

let () =
  Printf.printf
    "==== cont.73 near-2S0 asymptote (b=3 cap-binding): does (c+s)/S0 cross 2? \
     ====\n\n" ;
  Printf.printf
    "      g    a    S0 |  A1/S0   A2/S0  | #(c+s>=2S0)  #(c+s>=S0)\n" ;
  Printf.printf "  %s\n" (String.make 62 '-') ;
  let global_a1 = ref 0.0 and global_a2 = ref 0.0 and max_n2 = ref 0 in
  List.iter
    (fun g ->
      (* fine a-sweep to catch the true peak (coarse fractions under-shoot) *)
      let a = ref 0 in
      while !a <= g do
        let s0 = (3 * g) + !a in
        let stakes = List.init !a (fun _ -> 1) @ [g; g; g] in
        let max_ticks = (5 * s0 / 2) + 1000 in
        let ma1, ma2, n2, n1 = run ~max_ticks ~stakes in
        let r1 = Z.to_float ma1 /. float_of_int s0 in
        let r2 = Z.to_float ma2 /. float_of_int s0 in
        if r1 > !global_a1 then global_a1 := r1 ;
        if r2 > !global_a2 then global_a2 := r2 ;
        max_n2 := max !max_n2 n2 ;
        (* print only near-peak rows to keep output readable *)
        if r2 >= 1.5 then
          Printf.printf "  %7d %4d %6d | %.5f  %.5f |     %2d          %2d\n" g !a
            s0 r1 r2 n2 n1 ;
        a := !a + max 1 (g / 30)
      done)
    [512; 1024; 2048; 4096] ;
  Printf.printf
    "\n  GLOBAL sup A1/S0 = %.5f   sup A2/S0 = %.5f   max #(c+s>=2S0) = %d\n\n"
    !global_a1 !global_a2 !max_n2 ;
  if !max_n2 >= 2 then
    Printf.printf
      "  *** at_most_one_near2S0 BREACHED: two delegates >= 2*S0. ***\n"
  else if !max_n2 = 1 then
    Printf.printf
      "  One delegate reached c+s >= 2*S0 (A1 crossed 2): at_most_one still \
       holds (count<=1) but the bound is attained, not just approached.\n"
  else
    Printf.printf
      "  #(c+s>=2S0) = 0 at all finite g tested: A1 APPROACHES 2 as an \
       unattained sup ==> at_most_one_near2S0 holds (count=0), but c+s<2*S0 \
       has VANISHING margin (knife-edge proof at the REAL threshold).\n"
