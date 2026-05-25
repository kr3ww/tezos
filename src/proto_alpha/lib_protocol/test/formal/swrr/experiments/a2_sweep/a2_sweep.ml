(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Empirical sweep for [at_most_one_A2_preservation].

    For each (S0, stakes) in a small grid, run the extracted SwrrModel from
    clean genesis for [max_ticks] ticks; at each step count delegates
    satisfying A2 ([c_d = (n · s_d) mod S0] ∧ [(n · s_d) mod S0 + s_d ≥ S0]);
    log any step where the count exceeds 1.

    A counterexample disproves the property on reachable states.  Exhaustive
    sweep coverage with no counterexamples is strong evidence the property
    holds — and the dynamics traces can be inspected for the structural
    invariant that distinguishes reachable from bracket+sum-consistent
    unreachable states. *)

open SwrrModel

(* === Sweep parameters === *)

let s0_min = 4
let s0_max = 18
let d_min = 4
let d_max = 8
let max_ticks = 400

(* Family of concrete tie-break orders.  The LaTeX spec only requires ≺_𝒟
   to be a fixed strict total order on delegates; different concrete
   realisations may give different reachable trajectories. *)
type order_kind =
  | LexLT
  | LexGT
  | StakeFirstSmallerThenId
  | StakeFirstLargerThenId
  | Proto  (* proto-style history-dependent tick (see proto_tick below) *)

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
  | Proto ->
      (* Not used directly — proto_tick has its own per-iteration order. *)
      fun _ _ -> false

let kind_name = function
  | LexLT -> "lex<"
  | LexGT -> "lex>"
  | StakeFirstSmallerThenId -> "stake<,id<"
  | StakeFirstLargerThenId -> "stake>,id<"
  | Proto -> "proto-style"

let all_kinds =
  [LexLT; LexGT; StakeFirstSmallerThenId; StakeFirstLargerThenId; Proto]

(* === Proto-style tick (mimics swrr_sampler.ml:179-197) ===

   Differences vs the Rocq-extracted [tick]:
   - Increment happens INSIDE the fold (per-delegate, in iteration order).
   - Tie-break: "first delegate encountered with the maximum credit" — the
     winner is whoever appears EARLIEST in the iteration order among those
     with the post-increment maximum credit (because `Z.gtb` is strict;
     equal-credit candidates encountered later do not replace the current
     best).
   - List order MUTATES each tick: winner-with-reduced-credit goes to the
     head, then non-winners in REVERSE iteration order from this tick.
   - Initial list order: REVERSE of input stakes_pk (since proto builds
     init_credit_list via :: which prepends).  We model proto's input
     stakes_pk as ASCENDING pkh (= ascending id), so initial list = descending
     id. *)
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

(* === State construction === *)

let init_state stakes =
  List.mapi
    (fun i s ->
      mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero)
    stakes

(* === Bracket + A2 checks at step [n] === *)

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

(* === Enumerate compositions of [n] into [d] positive parts === *)

let rec compositions n d =
  if d = 0 then if n = 0 then [[]] else []
  else if d = 1 then if n >= 1 then [[n]] else []
  else
    let rec gen acc k =
      if k > n - (d - 1) then List.rev acc
      else
        let tail = compositions (n - k) (d - 1) in
        let cands = List.map (fun c -> k :: c) tail in
        gen (List.rev_append cands acc) (k + 1)
    in
    gen [] 1

(* === Per-scenario runner === *)

(** Returns
    - [`Ok] : no A2-count > 1 across [max_ticks] ticks.
    - [`Counter (n, a2_count, witnesses, st)] : counterexample at step [n]
      with [a2_count] A2 delegates ([witnesses] = ids of those A2). *)
let run_scenario ~kind ~order s0 stakes =
  let s0_z = Z.of_int s0 in
  let st0 =
    let st = init_state stakes in
    match kind with
    | Proto ->
        (* Proto's init_credit_list = reverse of stakes_pk; we model
           stakes_pk = ascending id, so initial list = descending id. *)
        List.rev st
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

(* === Pretty-printing === *)

let print_state st =
  List.iter
    (fun d ->
      Printf.printf "    d_id=%d  s=%s  c=%s\n"
        d.d_id (Z.to_string d.d_stake) (Z.to_string d.d_credit))
    st

let int_list_to_string xs = String.concat ";" (List.map string_of_int xs)

(* === Driver === *)

let sweep_with_kind kind =
  let total = ref 0 in
  let counters = ref [] in
  let bracket_viols = ref [] in
  for s0 = s0_min to s0_max do
    for d = d_min to d_max do
      if d <= s0 then begin
        let comps = compositions s0 d in
        List.iter
          (fun stakes ->
            incr total;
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
  (kind, !total, !bracket_viols, !counters)

let () =
  Printf.printf "==== SWRR at_most_one_A2 empirical sweep ====\n";
  Printf.printf "S0 ∈ [%d, %d], D ∈ [%d, %d], max_ticks=%d\n"
    s0_min s0_max d_min d_max max_ticks;
  Printf.printf "Testing %d concrete tie-break orders.\n\n" (List.length all_kinds);
  List.iter
    (fun kind ->
      let kind, total, bracket_viols, counters = sweep_with_kind kind in
      Printf.printf "---- Order: %s ----\n" (kind_name kind);
      Printf.printf "  Scenarios: %d, bracket viols: %d, A2-count CEs: %d\n"
        total (List.length bracket_viols) (List.length counters);
      if List.length counters > 0 then begin
        let by_d = Hashtbl.create 8 in
        List.iter
          (fun (_, stakes, _, _, _, _) ->
            let d = List.length stakes in
            let cur = try Hashtbl.find by_d d with Not_found -> 0 in
            Hashtbl.replace by_d d (cur + 1))
          counters;
        let pairs =
          Hashtbl.fold (fun k v acc -> (k, v) :: acc) by_d []
          |> List.sort (fun (a, _) (b, _) -> compare a b)
        in
        Printf.printf "  CEs by D: %s\n"
          (String.concat ", "
             (List.map (fun (d, n) -> Printf.sprintf "D=%d:%d" d n) pairs));
        Printf.printf "  First 3 CEs:\n";
        let firsts =
          let xs = List.rev counters in
          let rec take n = function
            | [] -> []
            | _ when n = 0 -> []
            | x :: rest -> x :: take (n - 1) rest
          in
          take 3 xs
        in
        List.iter
          (fun (s0, stakes, n, a2, ws, _st) ->
            Printf.printf "    S0=%d stakes=[%s] n=%d |A2|=%d A2_ids=[%s]\n"
              s0 (int_list_to_string stakes) n a2 (int_list_to_string ws))
          firsts
      end;
      if List.length bracket_viols > 0 then begin
        Printf.printf "  First bracket violation:\n";
        match List.rev bracket_viols with
        | (s0, stakes, n, _) :: _ ->
            Printf.printf "    S0=%d stakes=[%s] n=%d\n"
              s0 (int_list_to_string stakes) n
        | [] -> ()
      end;
      Printf.printf "\n")
    all_kinds
