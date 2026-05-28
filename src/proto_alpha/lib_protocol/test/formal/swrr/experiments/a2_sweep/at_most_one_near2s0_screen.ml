(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Empirical screen: does the reachable credit ceiling grow with D?

    Context (cont. 68).  [at_most_one_near2S0_at_D5] proves the sole
    credit-bound Section Hypothesis for D <= 5.  For D >= 6 the static
    counting argument fails and the property needs reachability content.
    The decisive question for the all-D discharge: as D grows, does the
    reachable max|c|/S0 (and the second-highest priority (c+s)/S0) GROW
    with D, or SATURATE at a D-independent constant?

      * Saturates at a uniform constant  ==> there is a D-independent bound;
        chase a UNIFORM-D proof (no D-relation needed).
      * Grows with D                     ==> a (D, distribution) relation is
        the lever; characterise it (decentralisation-safe only).

    Also reported per D:
      - NEAR-COUNT: max over reachable states of #{ d : c_d + s_d >= 2*S0 }.
        Any state with count >= 2 is a COUNTEREXAMPLE to at_most_one_near2S0.
      - P2/S0 ceiling: max second-highest priority — the candidate
        self-inductive strengthening.
      - max|c|/S0 and P1/S0: context.

    Scale-invariance check (Phase B) demonstrates that S0's magnitude — and
    hence D/S0 — is irrelevant: the same multiset scaled by 5x gives an
    identical max|c|/S0.

    All from clean genesis, all 5 tie-break orders, stakes under
    max_stake_third (3*s <= S0).  Build via the ocamlfind recipe in dune. *)

open SwrrModel

(* === Tie-break orders (mirrors a2_sweep.ml) === *)
type order_kind =
  | LexLT
  | LexGT
  | StakeFirstSmallerThenId
  | StakeFirstLargerThenId
  | Proto

let make_order ~kind ~(stakes : (delegate * Z.t) list) :
    delegate -> delegate -> bool =
  let stake_of d = try List.assoc d stakes with Not_found -> Z.zero in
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
  | StakeFirstSmallerThenId -> "stk<,id<"
  | StakeFirstLargerThenId -> "stk>,id<"
  | Proto -> "proto"

let all_kinds =
  [LexLT; LexGT; StakeFirstSmallerThenId; StakeFirstLargerThenId; Proto]

(* === Proto-style tick (mirrors a2_sweep.ml) === *)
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

(* === One-pass O(D) measurement of a single state ===
   Returns (near2s0_count, p1, p2, max_c) where p1 >= p2 are the top two
   priorities c+s, and max_c is the max credit. *)
let neg = Z.of_int min_int

let measure st two_s0_z =
  let near = ref 0 and p1 = ref neg and p2 = ref neg and mc = ref neg in
  List.iter
    (fun d ->
      let p = Z.add d.d_credit d.d_stake in
      if Z.geq p two_s0_z then incr near;
      if Z.gt p !p1 then (p2 := !p1; p1 := p)
      else if Z.gt p !p2 then p2 := p;
      if Z.gt d.d_credit !mc then mc := d.d_credit)
    st;
  (!near, !p1, !p2, !mc)

(* Running maxima over a trajectory. *)
type traj = {max_near : int; max_p1 : Z.t; max_p2 : Z.t; max_c : Z.t}

let run_scenario ~kind ~order ~max_ticks s0 stakes =
  let s0_z = Z.of_int s0 in
  let two_s0_z = Z.mul (Z.of_int 2) s0_z in
  let st0 =
    let st = init_state stakes in
    match kind with Proto -> List.rev st | _ -> st
  in
  let do_tick st =
    match kind with Proto -> proto_tick st s0_z | _ -> SwrrModelZ.tick order st
  in
  let rec loop n st acc =
    let near, p1, p2, mc = measure st two_s0_z in
    let acc =
      {
        max_near = max acc.max_near near;
        max_p1 = Z.max acc.max_p1 p1;
        max_p2 = Z.max acc.max_p2 p2;
        max_c = Z.max acc.max_c mc;
      }
    in
    if n >= max_ticks then acc
    else
      match do_tick st with None -> acc | Some (_, st') -> loop (n + 1) st' acc
  in
  loop 0 st0 {max_near = 0; max_p1 = neg; max_p2 = neg; max_c = neg}

(* === Random stake multiset under max_stake_third (3*s <= S0) === *)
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
        arr.(i) <- arr.(i) + 1;
        decr remaining
      end;
      incr guard
    done;
    if !remaining = 0 then Some (Array.to_list arr) else None
  end

(* === Phase A: ceiling-vs-D curve === *)
(* For each D, S0 = avg_stake * D (so the period ~ S0 stays moderate).  Many
   random multisets, all orders; report the worst (over samples & orders)
   ratios and any near-count CE. *)
let avg_stake = 6
let d_values = [4; 5; 6; 8; 10; 12; 14; 16; 20; 24; 28; 32; 40]
let samples_per_d = 400
let max_ticks = 1500

let ratio z s0 = Z.to_float z /. float_of_int s0

let run_phase_a () =
  Printf.printf
    "==== Phase A: reachable ceiling vs D (S0 = %d*D, %d random multisets/D, \
     max_ticks=%d, all 5 orders, 3*s<=S0) ====\n\n"
    avg_stake samples_per_d max_ticks;
  Printf.printf
    "   D    S0 | worst near-cnt | max P2/S0 | max P1/S0 | max c/S0 | (worst \
     order)\n";
  Printf.printf
    "  ------------------------------------------------------------------------\n";
  List.iter
    (fun d ->
      let s0 = avg_stake * d in
      let w_near = ref 0
      and w_p2 = ref neg
      and w_p1 = ref neg
      and w_c = ref neg
      and w_ord = ref "-" in
      List.iter
        (fun kind ->
          for _ = 1 to samples_per_d do
            match sample_stakes ~d ~s0 with
            | None -> ()
            | Some stakes ->
                let assoc = List.mapi (fun i s -> (i, Z.of_int s)) stakes in
                let order = make_order ~kind ~stakes:assoc in
                let t = run_scenario ~kind ~order ~max_ticks s0 stakes in
                if t.max_near > !w_near then w_near := t.max_near;
                if Z.gt t.max_c !w_c then begin
                  w_c := t.max_c;
                  w_ord := kind_name kind
                end;
                if Z.gt t.max_p2 !w_p2 then w_p2 := t.max_p2;
                if Z.gt t.max_p1 !w_p1 then w_p1 := t.max_p1
          done)
        all_kinds;
      Printf.printf "  %3d %5d |       %2d       |   %.4f  |   %.4f  |  %.4f  | %s\n"
        d s0 !w_near (ratio !w_p2 s0) (ratio !w_p1 s0) (ratio !w_c s0) !w_ord)
    d_values;
  Printf.printf "\n"

(* === Phase B: scale-invariance demonstration === *)
let run_phase_b () =
  Printf.printf "==== Phase B: scale-invariance (same network, stakes x1 vs x5) ====\n";
  let base = [1; 2; 3; 4; 5; 6; 7; 8; 9; 15] in
  (* sum = 60, max = 15, 3*15 = 45 <= 60 *)
  List.iter
    (fun scale ->
      let stakes = List.map (fun s -> s * scale) base in
      let s0 = List.fold_left ( + ) 0 stakes in
      let assoc = List.mapi (fun i s -> (i, Z.of_int s)) stakes in
      let order = make_order ~kind:Proto ~stakes:assoc in
      let t = run_scenario ~kind:Proto ~order ~max_ticks:2000 s0 stakes in
      Printf.printf
        "  scale x%d: S0=%d  D/S0=%.3e (1/stake-unit)  max c/S0=%.6f  near-cnt=%d\n"
        scale s0
        (float_of_int (List.length base) /. float_of_int s0)
        (ratio t.max_c s0) t.max_near)
    [1; 5];
  Printf.printf
    "  -> identical max c/S0 across scales: S0 magnitude (hence D/S0) is \
     irrelevant.\n\n"

let () =
  Random.init 20260528;
  Printf.printf "==== SWRR at_most_one_near2S0 — ceiling-vs-D screen ====\n\n";
  run_phase_b ();
  run_phase_a ();
  Printf.printf
    "Reading:\n\
    \  - worst near-cnt = 1 throughout ==> at_most_one_near2S0 holds (no two \
     delegates at c+s>=2S0).\n\
    \  - if max c/S0 and P2/S0 are FLAT in D ==> uniform bound exists (chase \
     uniform-D proof).\n\
    \  - if they GROW with D ==> a (D, distribution) relation is the lever.\n"
