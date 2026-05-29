(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** cont. 73 — does the structured family push proto to c >= 2*S0?  The REAL
    spec obligation is at_most_one_near2S0 (A^{(2)} < 2) ==> c < 2*S0.  The
    structured family already reaches c = 1.62*S0, A^{(1)} = 1.77*S0 with the
    1/3 cap NOT binding (max weight ~0.12).  This hunts the sup over a wide box
    [1^a, g^b], 3g <= S0, reporting the global max c/S0, max (c+s)/S0, and the
    max simultaneous near-2S0 count — and FLAGS any c >= 2*S0 (spec breach).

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

(* returns (max_c, max_a1, max_near2S0_count) over the trajectory *)
let run ~max_ticks ~(stakes : int list) =
  let s0 = List.fold_left ( + ) 0 stakes in
  let s0z = Z.of_int s0 in
  let two_s0 = Z.mul (Z.of_int 2) s0z in
  let st0 = List.rev (init_state stakes) in
  let rec loop n st (mc, ma1, mn2) =
    let n2_here =
      List.fold_left
        (fun acc d -> if Z.geq (Z.add d.d_credit d.d_stake) two_s0 then acc + 1 else acc)
        0 st
    in
    let mc =
      List.fold_left (fun b d -> Z.max b d.d_credit) mc st
    in
    let ma1 =
      List.fold_left (fun b d -> Z.max b (Z.add d.d_credit d.d_stake)) ma1 st
    in
    let mn2 = max mn2 n2_here in
    if n >= max_ticks then (mc, ma1, mn2)
    else
      match proto_tick st s0z with
      | None -> (mc, ma1, mn2)
      | Some (_, st') -> loop (n + 1) st' (mc, ma1, mn2)
  in
  (s0, loop 0 st0 (neg, neg, 0))

let max_ticks = 8000

let () =
  Printf.printf
    "==== cont.73 max-hunt: can [1^a, g^b] push proto c >= 2*S0? \
     (max_ticks=%d) ====\n\n"
    max_ticks ;
  let best_l = ref (neg, 0, 0, 0)
  (* (c, b, g, a) *)
  and best_a1 = ref (neg, 0, 0, 0)
  and max_n2 = ref 0
  and breach = ref None in
  let bs = [3; 4; 5; 6; 8; 10; 12; 16; 20] in
  let gs = [4; 8; 16; 32; 64; 128] in
  List.iter
    (fun b ->
      List.iter
        (fun g ->
          for a = 0 to 120 do
            let s0 = (b * g) + a in
            if 3 * g <= s0 then begin
              let stakes = List.init a (fun _ -> 1) @ List.init b (fun _ -> g) in
              let _, (mc, ma1, n2) = run ~max_ticks ~stakes in
              (let c0, _, _, _ = !best_l in
               if Z.gt (Z.mul mc (Z.of_int 1000000)) (Z.mul c0 (Z.of_int s0)) then
                 () ) ;
              (* track by RATIO: compare mc/s0 to stored best ratio via cross-mult *)
              let cur_l, bl, gl, al = !best_l in
              let s0l = (bl * gl) + al in
              if s0l = 0 || Z.gt (Z.mul mc (Z.of_int s0l)) (Z.mul cur_l (Z.of_int s0))
              then best_l := (mc, b, g, a) ;
              let cur_a, ba, ga, aa = !best_a1 in
              let s0a = (ba * ga) + aa in
              if s0a = 0 || Z.gt (Z.mul ma1 (Z.of_int s0a)) (Z.mul cur_a (Z.of_int s0))
              then best_a1 := (ma1, b, g, a) ;
              max_n2 := max !max_n2 n2 ;
              if Z.geq mc (Z.mul (Z.of_int 2) (Z.of_int s0)) && !breach = None then
                breach := Some (b, g, a, s0, mc)
            end
          done)
        gs)
    bs ;
  let pr tag (c, b, g, a) =
    let s0 = (b * g) + a in
    Printf.printf "  %s: %.4f*S0  at b=%d g=%d a=%d (D=%d, S0=%d, max wt=%.3f)\n"
      tag
      (Z.to_float c /. float_of_int s0)
      b g a (a + b) s0
      (float_of_int g /. float_of_int s0)
  in
  pr "GLOBAL max c/S0  " !best_l ;
  pr "GLOBAL max A1/S0 " !best_a1 ;
  Printf.printf "  GLOBAL max near-2S0 count = %d\n" !max_n2 ;
  (match !breach with
  | None ->
      Printf.printf
        "\n  NO breach: c < 2*S0 over the entire box, near-2S0 <= %d  ==>  the \
         REAL obligation at_most_one_near2S0 SURVIVES this adversarial family \
         (slack present).\n"
        !max_n2
  | Some (b, g, a, s0, mc) ->
      Printf.printf
        "\n  *** SPEC BREACH: c >= 2*S0 ***  b=%d g=%d a=%d S0=%d max c=%s \
         (%.4f*S0)  ==>  at_most_one_near2S0 / credit_bound EMPIRICALLY FALSE \
         on a reachable proto state.\n"
        b g a s0 (Z.to_string mc)
        (Z.to_float mc /. float_of_int s0))
