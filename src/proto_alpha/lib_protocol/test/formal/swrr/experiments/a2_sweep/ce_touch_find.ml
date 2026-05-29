(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** cont. 73 — DETERMINISTIC witness search: a cap-satisfying config from clean
    genesis whose proto (max-deficit move-to-front) trajectory reaches
    c_d = S0 exactly (L_d = 1), i.e. A^{(2)} = 1 at the prior step.

    This is the reproducible artifact behind Finding 2 (sibling of CE-LEX):
    the SHARPENED reframe target A^{(2)} < 1 is FALSE on the proto order — the
    boundary c = S0 is reachable.  We also report whether ANY config strictly
    exceeds c > S0 (expected: none under the cap, so the proto bound is the
    NON-STRICT c <= S0).

    Exhaustive over small multisets under 3*max <= S0.  Build via the ocamlfind
    recipe in dune. *)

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
          let winner_with_reduced =
            {best with d_credit = Z.sub best.d_credit total_stake_z}
          in
          Some (best.d_id, winner_with_reduced :: updated)

let init_state stakes =
  List.mapi
    (fun i s -> mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero)
    stakes

(* max credit reached over a proto trajectory of max_ticks steps *)
let max_credit ~max_ticks ~(stakes : int list) =
  let s0 = List.fold_left ( + ) 0 stakes in
  let s0z = Z.of_int s0 in
  let st0 = List.rev (init_state stakes) in
  let rec loop n st best =
    let here =
      List.fold_left (fun b d -> Z.max b d.d_credit) (Z.of_int min_int) st
    in
    let best = Z.max best here in
    if n >= max_ticks then best
    else match proto_tick st s0z with None -> best | Some (_, st') -> loop (n + 1) st' best
  in
  loop 0 st0 (Z.of_int min_int)

(* enumerate non-decreasing stake vectors of length d with entries in [1, hi] *)
let rec gen_vecs d hi lo =
  if d = 0 then [[]]
  else
    let rest_for v = List.map (fun tl -> v :: tl) (gen_vecs (d - 1) hi v) in
    List.concat_map rest_for (List.init (hi - lo + 1) (fun i -> lo + i))

let max_ticks = 4000

let () =
  Printf.printf
    "==== cont.73 deterministic search: proto reaches c = S0 (A^{(2)} = 1)? \
     ====\n\n" ;
  let touch = ref None and over = ref None and n_checked = ref 0 in
  let ds = [4; 5; 6; 7; 8] in
  List.iter
    (fun d ->
      let hi = if d <= 6 then 8 else 5 in
      List.iter
        (fun stakes ->
          let s0 = List.fold_left ( + ) 0 stakes in
          let mx = List.fold_left max 0 stakes in
          (* cap: 3*max <= S0; also need S0 > 0 and a non-trivial spread *)
          if 3 * mx <= s0 && s0 > 0 then begin
            incr n_checked ;
            let mc = max_credit ~max_ticks ~stakes in
            if Z.geq mc (Z.of_int s0) && !touch = None then
              touch := Some (d, s0, stakes, mc) ;
            if Z.gt mc (Z.of_int s0) && !over = None then
              over := Some (d, s0, stakes, mc)
          end)
        (gen_vecs d hi 1))
    ds ;
  Printf.printf "  configs checked (cap-satisfying): %d\n\n" !n_checked ;
  (match !touch with
  | None ->
      Printf.printf
        "  NO config reached c = S0 in the search box — A^{(2)} < 1 not \
         falsified here.\n"
  | Some (d, s0, stakes, mc) ->
      Printf.printf
        "  CE-TOUCH (smallest found): D=%d S0=%d stakes=[%s]\n\
        \    proto reaches max c = %s = %.4f*S0  ==>  L = 1, A^{(2)} = 1 at the \
         prior tick.\n\
        \    The SHARPENED reframe target A^{(2)} < 1 is FALSE on proto \
         (boundary reachable).\n"
        d s0
        (String.concat ";" (List.map string_of_int stakes))
        (Z.to_string mc)
        (Z.to_float mc /. float_of_int s0)) ;
  (match !over with
  | None ->
      Printf.printf
        "\n  NO config STRICTLY exceeded c > S0 in the search box  ==>  the \
         proto bound is the NON-STRICT c <= S0 (L <= 1); A^{(2)} <= 1.\n"
  | Some (d, s0, stakes, mc) ->
      Printf.printf
        "\n  STRICT OVERSHOOT c > S0: D=%d S0=%d stakes=[%s] max c = %s = \
         %.4f*S0\n"
        d s0
        (String.concat ";" (List.map string_of_int stakes))
        (Z.to_string mc)
        (Z.to_float mc /. float_of_int s0))
