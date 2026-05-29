(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Find a CONCRETE minimal counterexample showing the move-to-front tie-break
    is load-bearing for |c| < S0 (the cont. 71 reframe target A^{(2)} < 1).

    Searches random multisets under max_stake_third (3*s <= S0) at small D for
    a config where the lowest-id (lex<) order drives some delegate to
    c >= S0 (L >= 1, VIOLATING |c| < S0) while the proto move-to-front order
    keeps every credit strictly < S0.  Such a config is a machine-checkable
    witness that no tie-break-AGNOSTIC proof of |c| < S0 can exist — the
    sibling of CE2/CE3 (static insufficiency) for the tie-break axis.

    Prints the smallest-S0 such config found, with the first tick at which
    lex< crosses, both delegate states.  Build via the ocamlfind recipe. *)

open SwrrModel

let proto_tick (state : delegate_state list) (s0 : Z.t) =
  match state with
  | [] -> None
  | _ ->
      let best_opt, updated =
        List.fold_left
          (fun (best_opt, updated) d ->
            let new_d = {d with d_credit = Z.add d.d_credit d.d_stake} in
            match best_opt with
            | None -> (Some new_d, updated)
            | Some prev when Z.compare new_d.d_credit prev.d_credit > 0 ->
                (Some new_d, prev :: updated)
            | Some _ as x -> (x, new_d :: updated))
          (None, []) state
      in
      match best_opt with
      | None -> None
      | Some best ->
          Some
            ( best.d_id,
              {best with d_credit = Z.sub best.d_credit s0} :: updated )

let init_state stakes =
  List.mapi
    (fun i s -> mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero)
    stakes

(* Max credit reached over [max_ticks] from clean genesis, for a given order
   ([None] => proto move-to-front). *)
let max_credit ~proto ~order ~max_ticks s0 stakes =
  let s0_z = Z.of_int s0 in
  let st0 = if proto then List.rev (init_state stakes) else init_state stakes in
  let rec loop n st mc =
    let mc =
      List.fold_left (fun a d -> Z.max a d.d_credit) mc st
    in
    if n >= max_ticks then mc
    else
      let nxt =
        if proto then proto_tick st s0_z else SwrrModelZ.tick order st
      in
      match nxt with None -> mc | Some (_, st') -> loop (n + 1) st' mc
  in
  loop 0 st0 (Z.of_int min_int)

let sample_stakes ~d ~s0 =
  let cap = s0 / 3 in
  if cap < 1 || d > s0 || d * cap < s0 then None
  else begin
    let arr = Array.make d 1 in
    let remaining = ref (s0 - d) in
    let guard = ref 0 in
    while !remaining > 0 && !guard < 1_000_000 do
      let i = Random.int d in
      if arr.(i) < cap then (arr.(i) <- arr.(i) + 1 ; decr remaining) ;
      incr guard
    done ;
    if !remaining = 0 then Some (Array.to_list arr) else None
  end

let () =
  Random.init 20260529 ;
  Printf.printf
    "==== Searching for a lex< CE (lex< reaches c>=S0, proto stays c<S0) ====\n\n" ;
  let best = ref None in
  for d = 4 to 8 do
    for s0 = d to 60 do
      for _ = 1 to 4000 do
        match sample_stakes ~d ~s0 with
        | None -> ()
        | Some stakes ->
            let assoc = List.mapi (fun i s -> (i, Z.of_int s)) stakes in
            let order a b =
              let _ = assoc in
              a < b
            in
            let mc_lex = max_credit ~proto:false ~order ~max_ticks:2000 s0 stakes in
            let mc_proto =
              max_credit ~proto:true ~order ~max_ticks:2000 s0 stakes
            in
            let s0z = Z.of_int s0 in
            if Z.geq mc_lex s0z && Z.lt mc_proto s0z then
              match !best with
              | Some (bs0, _, _, _, _) when bs0 <= s0 -> ()
              | _ -> best := Some (s0, d, stakes, mc_lex, mc_proto)
      done
    done
  done ;
  (match !best with
  | None -> Printf.printf "  (no CE found in search range)\n"
  | Some (s0, d, stakes, mc_lex, mc_proto) ->
      Printf.printf "  MINIMAL-S0 CE FOUND:\n" ;
      Printf.printf "    D = %d   S0 = %d   3*max_stake = %d (<= S0 ok)\n" d s0
        (3 * List.fold_left max 0 stakes) ;
      Printf.printf "    stakes = [%s]\n"
        (String.concat "; " (List.map string_of_int stakes)) ;
      Printf.printf "    lex<  max credit = %s  (c/S0 = %.4f, L = %.4f) >= S0 => VIOLATES |c|<S0\n"
        (Z.to_string mc_lex)
        (Z.to_float mc_lex /. float_of_int s0)
        (Z.to_float mc_lex /. float_of_int s0) ;
      Printf.printf "    proto max credit = %s  (c/S0 = %.4f, L = %.4f) <  S0 => holds\n"
        (Z.to_string mc_proto)
        (Z.to_float mc_proto /. float_of_int s0)
        (Z.to_float mc_proto /. float_of_int s0) ;
      Printf.printf
        "\n  => move-to-front is LOAD-BEARING: this config separates the two\n\
        \     tie-break orders, so |c|<S0 has NO tie-break-agnostic proof.\n") ;
  Printf.printf "\n"
