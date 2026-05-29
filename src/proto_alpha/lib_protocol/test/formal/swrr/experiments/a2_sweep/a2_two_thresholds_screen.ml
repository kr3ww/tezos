(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** cont. 73 — proto-order ceilings at BOTH thresholds (S0 and 2*S0).

    The edf_maxdeficit screen surfaced, at D=8 (seed 20260530), a proto state
    with max c/S0 = 1.000 and proto_miss > 0 — i.e. the proto reaches
    L_d = c_d/S0 = 1, which back-propagates to A^{(2)} >= 1 at the prior step.
    That contradicts the cont. 71/72 claim that the SHARPENED reframe target
    A^{(2)} < 1 holds on proto.  This screen settles, adversarially:

      (a) does proto ever reach c_d = S0 exactly (boundary touch, L = 1)?
      (b) does proto ever STRICTLY exceed c_d > S0 (genuine L > 1 overshoot)?
      (c) the (c+s)/S0 ceiling  =  max augmented lag A^{(1)} on proto;
      (d) near-S0-count  = #{c+s >= S0}  (the SHARPENED A^{(2)} obligation);
      (e) near-2S0-count = #{c+s >= 2*S0} (the REAL spec obligation
          at_most_one_near2S0, i.e. A^{(2)} < 2).

    The strategic point: the SPEC needs only at_most_one_near2S0 (A^{(2)} < 2,
    threshold 2*S0).  cont. 72 declared the bound "must be exactly tight,
    slack-constant insufficient" — but that tightness is for the SELF-INFLICTED
    < 1 sharpening.  If the (c+s)/S0 ceiling is uniformly well below 2 (with a
    constant margin), then the REAL obligation has uniform slack and a
    loose-but-uniform bound suffices for it, even though the < 1 sharpening is
    knife-edge / false at the boundary.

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
          let winner_with_reduced =
            {best with d_credit = Z.sub best.d_credit total_stake_z}
          in
          Some (best.d_id, winner_with_reduced :: updated)

let init_state stakes =
  List.mapi
    (fun i s -> mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero)
    stakes

let neg = Z.of_int min_int

type acc = {
  max_c : Z.t;  (** max credit numerator (L^max * S0) *)
  max_a1 : Z.t;  (** max priority c+s (A^{(1)} * S0) *)
  max_nearS0 : int;  (** max #{c+s >= S0} simultaneously *)
  max_near2S0 : int;  (** max #{c+s >= 2*S0} simultaneously *)
}

let empty = {max_c = neg; max_a1 = neg; max_nearS0 = 0; max_near2S0 = 0}

let measure st s0z =
  let nearS0 = ref 0
  and near2S0 = ref 0
  and a1 = ref neg
  and mc = ref neg in
  List.iter
    (fun d ->
      let p = Z.add d.d_credit d.d_stake in
      if Z.geq p s0z then incr nearS0 ;
      if Z.geq p (Z.mul (Z.of_int 2) s0z) then incr near2S0 ;
      if Z.gt p !a1 then a1 := p ;
      if Z.gt d.d_credit !mc then mc := d.d_credit)
    st ;
  (!nearS0, !near2S0, !a1, !mc)

let run ~max_ticks ~(stakes : int list) =
  let s0 = List.fold_left ( + ) 0 stakes in
  let s0z = Z.of_int s0 in
  let st0 = List.rev (init_state stakes) in
  let rec loop n st a =
    let nearS0, near2S0, a1, mc = measure st s0z in
    let a =
      {
        max_c = Z.max a.max_c mc;
        max_a1 = Z.max a.max_a1 a1;
        max_nearS0 = max a.max_nearS0 nearS0;
        max_near2S0 = max a.max_near2S0 near2S0;
      }
    in
    if n >= max_ticks then a
    else
      match proto_tick st s0z with None -> a | Some (_, st') -> loop (n + 1) st' a
  in
  (s0, loop 0 st0 empty)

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

let ratio z s0 = Z.to_float z /. float_of_int s0

let d_values = [4; 5; 6; 7; 8; 9; 10; 12; 16; 20; 24; 32; 40; 50; 60]

let avg_stake = 6

let samples_per_d = 2000

let max_ticks = 3000

let () =
  Random.init 20260530 ;
  Printf.printf
    "==== cont.73 proto ceilings at S0 and 2*S0 (S0=%d*D, %d multisets/D, \
     max_ticks=%d, 3*s<=S0, ADVERSARIAL) ====\n\n"
    avg_stake samples_per_d max_ticks ;
  Printf.printf
    "    D     S0 | max L=c/S0  max A1=(c+s)/S0 | max #(c+s>=S0)  max \
     #(c+s>=2S0) | c>=S0?  c>S0?\n" ;
  Printf.printf "  %s\n" (String.make 92 '-') ;
  (* track the first config that reaches c >= S0 (boundary touch) and c > S0
     (strict overshoot), for a concrete witness. *)
  let touch_witness = ref None and over_witness = ref None in
  List.iter
    (fun d ->
      let s0 = avg_stake * d in
      let worst = ref empty and n_samp = ref 0 in
      for _ = 1 to samples_per_d do
        match sample_stakes ~d ~s0 with
        | None -> ()
        | Some stakes ->
            incr n_samp ;
            let _, a = run ~max_ticks ~stakes in
            if Z.geq a.max_c (Z.of_int s0) && !touch_witness = None then
              touch_witness := Some (d, s0, stakes, a.max_c) ;
            if Z.gt a.max_c (Z.of_int s0) && !over_witness = None then
              over_witness := Some (d, s0, stakes, a.max_c) ;
            if Z.gt a.max_c !worst.max_c then worst := {!worst with max_c = a.max_c} ;
            if Z.gt a.max_a1 !worst.max_a1 then
              worst := {!worst with max_a1 = a.max_a1} ;
            if a.max_nearS0 > !worst.max_nearS0 then
              worst := {!worst with max_nearS0 = a.max_nearS0} ;
            if a.max_near2S0 > !worst.max_near2S0 then
              worst := {!worst with max_near2S0 = a.max_near2S0}
      done ;
      let w = !worst in
      Printf.printf
        "  %3d %6d |   %.4f       %.4f      |      %2d              %2d        \
         | %s     %s\n"
        d s0
        (ratio w.max_c s0)
        (ratio w.max_a1 s0)
        w.max_nearS0 w.max_near2S0
        (if Z.geq w.max_c (Z.of_int s0) then "YES" else "no ")
        (if Z.gt w.max_c (Z.of_int s0) then "YES" else "no "))
    d_values ;
  Printf.printf "\n" ;
  (match !touch_witness with
  | None -> Printf.printf "No config reached c >= S0 (boundary never touched).\n"
  | Some (d, s0, stakes, mc) ->
      Printf.printf
        "BOUNDARY TOUCH (c >= S0): D=%d S0=%d stakes=[%s] max_c=%s (= %.4f*S0)\n"
        d s0
        (String.concat ";" (List.map string_of_int stakes))
        (Z.to_string mc) (ratio mc s0)) ;
  (match !over_witness with
  | None ->
      Printf.printf
        "No config STRICTLY exceeded c > S0  ==>  proto upper bound is c <= S0 \
         (L <= 1), boundary touched but never crossed.\n"
  | Some (d, s0, stakes, mc) ->
      Printf.printf
        "STRICT OVERSHOOT (c > S0): D=%d S0=%d stakes=[%s] max_c=%s (= \
         %.4f*S0)\n"
        d s0
        (String.concat ";" (List.map string_of_int stakes))
        (Z.to_string mc) (ratio mc s0)) ;
  Printf.printf
    "\n\
     Reading:\n\
    \  near-2S0 column = 0 everywhere  ==> the REAL spec obligation\n\
    \     at_most_one_near2S0 (A^{(2)} < 2) holds with the (c+s)/S0 ceiling as\n\
    \     its uniform margin; a loose-but-uniform bound suffices for it.\n\
    \  c>=S0 = YES somewhere  ==> the SHARPENED < 1 reframe target A^{(2)} < 1\n\
    \     is FALSE on proto (boundary reachable); re-target the dynamical\n\
    \     attack at the slack REAL threshold, not the knife-edge < 1.\n"
