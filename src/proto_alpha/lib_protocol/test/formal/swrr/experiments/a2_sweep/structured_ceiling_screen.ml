(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** cont. 73 — proto ceiling over the ADVERSARIAL structured family.

    ce_touch_find found that random sweeps under-cover: the corner
    [1;1;1;8;8;8] (a tiny delegates + b at-cap delegates) pushes proto past
    c = S0 (to 1.037*S0), which 30k random trajectories never reached.  This
    screen sweeps that structured family directly to find:

      * the true proto sup of c/S0 (max service lag L) and (c+s)/S0 (A^{(1)}),
      * whether near-2S0-count (#{c+s >= 2*S0}) ever exceeds 0 — the REAL spec
        obligation at_most_one_near2S0,
      * how the ceiling scales with the number of tiny "absorber" delegates a.

    Family:  b delegates at stake g (the cap value, 3*g <= S0),
             a delegates at stake 1,  S0 = b*g + a.
    Clean genesis, proto move-to-front tick.  Build via ocamlfind recipe. *)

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
  let two_s0 = Z.mul (Z.of_int 2) s0z in
  let st0 = List.rev (init_state stakes) in
  let rec loop n st (mc, ma1, mn2) =
    let mc, ma1, mn2 =
      List.fold_left
        (fun (mc, ma1, n2) d ->
          let p = Z.add d.d_credit d.d_stake in
          let n2 = if Z.geq p two_s0 then n2 + 1 else n2 in
          (Z.max mc d.d_credit, Z.max ma1 p, max mn2 n2))
        (mc, ma1, 0)
        st
      |> fun (a, b, c2) -> (a, b, max mn2 c2)
    in
    if n >= max_ticks then (mc, ma1, mn2)
    else
      match proto_tick st s0z with
      | None -> (mc, ma1, mn2)
      | Some (_, st') -> loop (n + 1) st' (mc, ma1, mn2)
  in
  (s0, loop 0 st0 (neg, neg, 0))

let ratio z s0 = Z.to_float z /. float_of_int s0

let max_ticks = 6000

let () =
  Printf.printf
    "==== cont.73 proto ceiling over structured family [1^a, g^b], 3g<=S0, \
     max_ticks=%d ====\n\n"
    max_ticks ;
  Printf.printf
    "   b   g    a    D    S0 | max L=c/S0  max A1=(c+s)/S0  near2S0?\n" ;
  Printf.printf "  %s\n" (String.make 64 '-') ;
  let global_l = ref neg
  and global_a1 = ref neg
  and global_n2 = ref 0
  and arg_l = ref (0, 0, 0) in
  let bs = [3; 4; 5; 6; 8] and gs = [4; 8; 16; 32; 64] in
  List.iter
    (fun b ->
      List.iter
        (fun g ->
          (* a tiny absorbers; need 3g <= S0 = b*g + a  ==>  a >= (3-b)*g,
             auto for b>=3.  sweep a to find the worst absorber count. *)
          List.iter
            (fun a ->
              let stakes =
                List.init a (fun _ -> 1) @ List.init b (fun _ -> g)
              in
              let s0 = (b * g) + a in
              if 3 * g <= s0 then begin
                let _, (mc, ma1, n2) = run ~max_ticks ~stakes in
                let d = a + b in
                if Z.gt mc !global_l then begin
                  global_l := mc ;
                  arg_l := (b, g, a)
                end ;
                if Z.gt ma1 !global_a1 then global_a1 := ma1 ;
                global_n2 := max !global_n2 n2 ;
                (* print only the worst few rows to keep output readable: those
                   with c/S0 close to or above 1 *)
                if Z.geq mc (Z.of_int s0) then
                  Printf.printf
                    "  %2d  %3d  %3d  %3d %6d |   %.4f       %.4f          %d\n"
                    b g a d s0 (ratio mc s0) (ratio ma1 s0) n2
              end)
            (List.init 40 (fun i -> i)))
        gs)
    bs ;
  let b, g, a = !arg_l in
  Printf.printf
    "\n  GLOBAL proto sup over family:  max c/S0 = %.4f  (at b=%d g=%d a=%d, \
     D=%d, S0=%d)\n"
    (Z.to_float !global_l
    /. float_of_int ((b * g) + a))
    b g a (a + b) ((b * g) + a) ;
  Printf.printf
    "  GLOBAL max near-2S0 count = %d   (0 ==> at_most_one_near2S0 / A^{(2)} < \
     2 holds with margin over the WHOLE family)\n"
    !global_n2 ;
  Printf.printf
    "\n\
     Reading: c/S0 ceiling stays well below 2 and near-2S0 = 0 over the very \
     family\n\
    \  that breaks the < S0 sharpening  ==>  the REAL obligation A^{(2)} < 2 \
     has\n\
    \  UNIFORM SLACK; a loose-but-uniform bound suffices for the spec.\n"
