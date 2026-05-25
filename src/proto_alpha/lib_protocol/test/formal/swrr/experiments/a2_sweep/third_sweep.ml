(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Max-stake third bound sweep for [at_most_one_A2_preservation].

    Validates the [max_stake_third_bound] precondition (3·max ≤ S0) on
    reachable-from-genesis configurations, complementing the earlier
    [nodup_sweep_extended.ml] which tested the stricter [4·max ≤ S0].

    The third bound aligns with Tenderbake's BFT safety bound (< 1/3);
    this sweep specifically targets the newly admitted regime
    S0/4 < max ≤ S0/3 to ensure zero counterexamples under the looser
    precondition.

    Expected outcome: 0 CEs across all swept configurations / orders.
    A non-zero count would falsify the residual reachability conjecture
    under [max_stake_third_bound]. *)

open SwrrModel

let s0_min = 60
let s0_max = 105
let d_min = 4
let d_max = 12
let max_ticks = 600

type order_kind =
  | LexLT
  | LexGT
  | StakeFirstSmallerThenId
  | StakeFirstLargerThenId
  | Proto

let make_order ~kind ~(stakes : (delegate * Z.t) list) :
    delegate -> delegate -> bool =
  let stake_of d =
    try List.assoc d stakes with Not_found -> Z.zero
  in
  match kind with
  | LexLT -> ( < )
  | LexGT -> ( > )
  | StakeFirstSmallerThenId ->
      fun a b ->
        let cmp = Z.compare (stake_of a) (stake_of b) in
        if cmp <> 0 then cmp < 0 else a < b
  | StakeFirstLargerThenId ->
      fun a b ->
        let cmp = Z.compare (stake_of a) (stake_of b) in
        if cmp <> 0 then cmp > 0 else a < b
  | Proto -> fun _ _ -> false

let kind_name = function
  | LexLT -> "lex<"
  | LexGT -> "lex>"
  | StakeFirstSmallerThenId -> "stake<,id<"
  | StakeFirstLargerThenId -> "stake>,id<"
  | Proto -> "proto-style"

let all_kinds =
  [LexLT; LexGT; StakeFirstSmallerThenId; StakeFirstLargerThenId; Proto]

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
    (fun i s ->
      mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero)
    stakes

let r_at n s s0 = Z.rem (Z.mul (Z.of_int n) s) s0

let in_bracket d s0 n =
  let r = r_at n d.d_stake s0 in
  Z.equal d.d_credit r || Z.equal d.d_credit (Z.sub r s0)

let is_a2 d s0 n =
  let r = r_at n d.d_stake s0 in
  Z.equal d.d_credit r && Z.geq (Z.add r d.d_stake) s0

let count_a2 n st s0 =
  List.fold_left
    (fun acc d -> if is_a2 d s0 n then acc + 1 else acc)
    0 st

let bracket_holds n st s0 =
  List.for_all (fun d -> in_bracket d s0 n) st

let distinct_stake_partitions s0 d =
  let acc = ref [] in
  let rec gen prefix min_val remaining slots =
    if slots = 0 then begin
      if remaining = 0 then acc := List.rev prefix :: !acc
    end
    else
      let min_needed_for_rest =
        fun v -> (slots - 1) * v + (slots * (slots - 1)) / 2
      in
      let rec try_v v =
        if v > remaining then ()
        else if v + min_needed_for_rest v > remaining then ()
        else begin
          gen (v :: prefix) (v + 1) (remaining - v) (slots - 1);
          try_v (v + 1)
        end
      in
      try_v min_val
  in
  gen [] 1 s0 d;
  List.rev !acc

let run_scenario ~kind ~order s0 stakes =
  let s0_z = Z.of_int s0 in
  let st0 =
    let st = init_state stakes in
    match kind with
    | Proto -> List.rev st
    | _ -> st
  in
  let do_tick st =
    match kind with
    | Proto -> proto_tick st s0_z
    | _ -> SwrrModelZ.tick order st
  in
  let rec loop n st =
    if n > max_ticks then `Ok
    else if not (bracket_holds n st s0_z) then
      `BracketViolation (n, st)
    else
      let a2 = count_a2 n st s0_z in
      if a2 > 1 then
        let witnesses =
          List.filter_map
            (fun d -> if is_a2 d s0_z n then Some d.d_id else None)
            st
        in
        `Counter (n, a2, witnesses, st)
      else
        match do_tick st with
        | None -> `Ok
        | Some (_, st') -> loop (n + 1) st'
  in
  loop 0 st0

let int_list_to_string xs = String.concat ";" (List.map string_of_int xs)

let sweep_with_kind kind =
  let total = ref 0 in
  let total_third_only = ref 0 in
  let counters = ref [] in
  let bracket_viols = ref [] in
  for s0 = s0_min to s0_max do
    for d = d_min to d_max do
      if d <= s0 then begin
        let all_comps = distinct_stake_partitions s0 d in
        (* Filter: 3 * max(stakes) <= S0 (max-stake third bound — aligned
           with Tenderbake's < 1/3 BFT bound). *)
        let comps =
          List.filter
            (fun stakes ->
              let m = List.fold_left max 0 stakes in
              3 * m <= s0)
            all_comps
        in
        List.iter
          (fun stakes ->
            incr total;
            (* Sub-tally: configurations newly admitted by the looser
               bound (would be excluded under the prior 4·max ≤ S0). *)
            let m = List.fold_left max 0 stakes in
            if 4 * m > s0 then incr total_third_only;
            let stake_assoc =
              List.mapi (fun i s -> (i, Z.of_int s)) stakes
            in
            let order = make_order ~kind ~stakes:stake_assoc in
            match run_scenario ~kind ~order s0 stakes with
            | `Ok -> ()
            | `Counter (n, a2, ws, st) ->
                counters := (s0, stakes, n, a2, ws, st) :: !counters
            | `BracketViolation (n, st) ->
                bracket_viols := (s0, stakes, n, st) :: !bracket_viols)
          comps
      end
    done
  done;
  (kind, !total, !total_third_only, !bracket_viols, !counters)

let () =
  Printf.printf "==== SWRR at_most_one_A2 sweep — MAX-STAKE THIRD BOUND ====\n";
  Printf.printf "S0 ∈ [%d, %d], D ∈ [%d, %d], max_ticks=%d\n"
    s0_min s0_max d_min d_max max_ticks;
  Printf.printf "Filter: 3*max(stakes) <= S0 (Tenderbake-aligned BFT bound).\n";
  Printf.printf "Sub-tally [third-only]: configs with 4*max > S0 (newly admitted vs quarter bound).\n";
  Printf.printf "Testing %d tie-break orders.\n\n" (List.length all_kinds);
  let any_ce = ref false in
  List.iter
    (fun kind ->
      let kind, total, third_only, bracket_viols, counters =
        sweep_with_kind kind
      in
      Printf.printf "---- Order: %s ----\n" (kind_name kind);
      Printf.printf
        "  Scenarios: %d (of which %d are third-only, i.e. 4*max > S0)\n"
        total third_only;
      Printf.printf "  Bracket viols: %d, A2-count CEs: %d\n"
        (List.length bracket_viols) (List.length counters);
      if List.length counters > 0 then begin
        any_ce := true;
        Printf.printf "  First 5 CEs:\n";
        let firsts =
          let xs = List.rev counters in
          let rec take n = function
            | [] -> []
            | _ when n = 0 -> []
            | x :: rest -> x :: take (n - 1) rest
          in
          take 5 xs
        in
        List.iter
          (fun (s0, stakes, n, a2, ws, _st) ->
            Printf.printf "    S0=%d stakes=[%s] n=%d |A2|=%d A2_ids=[%s]\n"
              s0 (int_list_to_string stakes) n a2 (int_list_to_string ws))
          firsts
      end;
      Printf.printf "\n")
    all_kinds;
  if !any_ce then begin
    Printf.printf
      "RESULT: ❌ counterexamples EXIST under max_stake_third_bound.\n";
    Printf.printf
      "The bound relaxation breaks empirical validation — investigate.\n";
    exit 1
  end else begin
    Printf.printf
      "RESULT: ✅ zero counterexamples across all orders.\n";
    Printf.printf
      "max_stake_third_bound empirically validated; the conjecture\n";
    Printf.printf
      "holds under the production-aligned (Tenderbake) precondition.\n"
  end
