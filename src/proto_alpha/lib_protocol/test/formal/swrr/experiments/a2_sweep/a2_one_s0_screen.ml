(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Empirical screen for the cont. 71 LAG-COORDINATE reframing.

    The reframed credit-bound obligation collapses (winner branch FREE) to:

       A^{(2)}(n) < 1   <==>   P2 < S0   <==>   at most one delegate has
       c_d + s_d >= S0,

    i.e. the proto-order target |c| < S0 (L_d < 1) at the *S0* threshold —
    exactly HALF the abstract 2*S0 Hypothesis CE2/CE3 killed statically.

    This screen answers two decisive questions the prior 2*S0 screen did NOT,
    because it (a) uses the *S0* threshold and (b) breaks results out PER
    TIE-BREAK ORDER rather than reporting the worst-over-orders:

      Q1 (target true on proto?).  On the proto move-to-front order, is
         P2/S0 < 1 (equivalently near-S0-count <= 1, equivalently max c/S0
         = max L < 1), uniformly across D = 4..60?

      Q2 (tie-break load-bearing?).  Does the lowest-id (lex<) order
         OVERSHOOT — reach P2/S0 >= 1 / near-S0-count >= 2 / max c/S0 >= 1 —
         on a tie-heavy config, confirming the note's claim (~1.25*S0) that
         no tie-break-agnostic proof of |c| < S0 can exist?

    Phase A: random multisets under max_stake_third (3*s <= S0), D = 4..60,
             ALL 5 orders, per-order columns.
    Phase B: TIE-HEAVY targeted configs (equal stakes; near-equal; few
             distinct values) where the proto vs lex< gap should be widest.

    All from clean genesis.  Build via the ocamlfind recipe in dune. *)

open SwrrModel

(* === Tie-break orders (mirrors at_most_one_near2s0_screen.ml) === *)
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
  | StakeFirstSmallerThenId -> "stk<id<"
  | StakeFirstLargerThenId -> "stk>id<"
  | Proto -> "proto"

let all_kinds =
  [Proto; LexLT; LexGT; StakeFirstSmallerThenId; StakeFirstLargerThenId]

(* === Proto-style tick: move-to-front on win, first-in-list wins ties === *)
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

(* Measure at the S0 threshold: near = #{ d : c+s >= S0 }, top two priorities,
   max credit. *)
let measure st s0_z =
  let near = ref 0 and p1 = ref neg and p2 = ref neg and mc = ref neg in
  List.iter
    (fun d ->
      let p = Z.add d.d_credit d.d_stake in
      if Z.geq p s0_z then incr near;
      if Z.gt p !p1 then (p2 := !p1 ; p1 := p)
      else if Z.gt p !p2 then p2 := p ;
      if Z.gt d.d_credit !mc then mc := d.d_credit)
    st ;
  (!near, !p1, !p2, !mc)

type traj = {max_near : int; max_p1 : Z.t; max_p2 : Z.t; max_c : Z.t}

let run_scenario ~kind ~order ~max_ticks s0 stakes =
  let s0_z = Z.of_int s0 in
  let st0 =
    let st = init_state stakes in
    match kind with Proto -> List.rev st | _ -> st
  in
  let do_tick st =
    match kind with Proto -> proto_tick st s0_z | _ -> SwrrModelZ.tick order st
  in
  let rec loop n st acc =
    let near, p1, p2, mc = measure st s0_z in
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

let ratio z s0 = Z.to_float z /. float_of_int s0

(* === random multiset under max_stake_third (3*s <= S0) === *)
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

(* For each (D, order): worst over samples of (near-S0-count, P2/S0, maxc/S0). *)
let d_values = [4; 5; 6; 8; 10; 12; 16; 20; 24; 32; 40; 50; 60]

let avg_stake = 6

let samples_per_d = 600

let max_ticks = 2000

let run_phase_a () =
  Printf.printf
    "==== Phase A: per-order S0-threshold ceiling vs D (S0=%d*D, %d \
     multisets/D, max_ticks=%d, 3*s<=S0) ====\n\n"
    avg_stake samples_per_d max_ticks ;
  Printf.printf
    "         | %-22s | %-22s | %-22s | %-22s | %-22s\n"
    "proto" "lex<" "lex>" "stk<id<" "stk>id<" ;
  Printf.printf
    "    D    | nearS0  P2/S0  c/S0  | nearS0  P2/S0  c/S0  | nearS0  P2/S0  \
     c/S0  | nearS0  P2/S0  c/S0  | nearS0  P2/S0  c/S0 \n" ;
  Printf.printf
    "  %s\n"
    (String.make 124 '-') ;
  List.iter
    (fun d ->
      let s0 = avg_stake * d in
      Printf.printf "  %3d %4d|" d s0 ;
      List.iter
        (fun kind ->
          let w_near = ref 0 and w_p2 = ref neg and w_c = ref neg in
          for _ = 1 to samples_per_d do
            match sample_stakes ~d ~s0 with
            | None -> ()
            | Some stakes ->
                let assoc = List.mapi (fun i s -> (i, Z.of_int s)) stakes in
                let order = make_order ~kind ~stakes:assoc in
                let t = run_scenario ~kind ~order ~max_ticks s0 stakes in
                if t.max_near > !w_near then w_near := t.max_near ;
                if Z.gt t.max_p2 !w_p2 then w_p2 := t.max_p2 ;
                if Z.gt t.max_c !w_c then w_c := t.max_c
          done ;
          Printf.printf
            "  %2d  %.3f %.3f |"
            !w_near
            (ratio !w_p2 s0)
            (ratio !w_c s0))
        all_kinds ;
      Printf.printf "\n")
    d_values ;
  Printf.printf "\n"

(* === Phase B: tie-heavy targeted configs ===
   Equal stakes and few-distinct-value configs maximise A_d ties, where the
   move-to-front vs lex< gap should be widest. *)
let tie_configs =
  [
    ("equal D=4", [1; 1; 1; 1]);
    ("equal D=6", [1; 1; 1; 1; 1; 1]);
    ("equal D=12", List.init 12 (fun _ -> 1));
    ("equal D=24", List.init 24 (fun _ -> 1));
    ("2-class D=6 (3x2,3x1)", [2; 2; 2; 1; 1; 1]);
    ("near-eq D=9 (8x1,1x1)", List.init 9 (fun _ -> 1));
    ("3-class D=9", [3; 3; 3; 2; 2; 2; 1; 1; 1]);
    ("dup-heavy D=10", [3; 3; 3; 3; 3; 3; 3; 3; 3; 3]);
    ("cap-edge D=4 (each=cap)", [1; 1; 1; 1]);
  ]

let run_phase_b () =
  Printf.printf
    "==== Phase B: tie-heavy configs (max_ticks=%d) — proto vs lex< gap ====\n\n"
    max_ticks ;
  Printf.printf
    "  %-26s  S0 | %-20s | %-20s\n"
    "config"
    "proto: nearS0 c/S0"
    "lex< : nearS0 c/S0" ;
  Printf.printf "  %s\n" (String.make 74 '-') ;
  List.iter
    (fun (name, stakes) ->
      let s0 = List.fold_left ( + ) 0 stakes in
      let assoc = List.mapi (fun i s -> (i, Z.of_int s)) stakes in
      let tp =
        run_scenario ~kind:Proto
          ~order:(make_order ~kind:Proto ~stakes:assoc)
          ~max_ticks s0 stakes
      in
      let tl =
        run_scenario ~kind:LexLT
          ~order:(make_order ~kind:LexLT ~stakes:assoc)
          ~max_ticks s0 stakes
      in
      Printf.printf
        "  %-26s %4d |    %2d    %.4f     |    %2d    %.4f\n"
        name s0 tp.max_near (ratio tp.max_c s0) tl.max_near
        (ratio tl.max_c s0))
    tie_configs ;
  Printf.printf "\n"

let () =
  Random.init 20260529 ;
  Printf.printf
    "==== SWRR cont.71 reframe: A^{(2)} < 1  <=>  P2 < S0  screen ====\n\n" ;
  run_phase_b () ;
  run_phase_a () ;
  Printf.printf
    "Reading:\n\
    \  Q1 PROTO: nearS0<=1 AND P2/S0<1 AND c/S0<1 across all D  ==> the\n\
    \     reframed obligation A^{(2)}<1 is TRUE on the move-to-front order\n\
    \     (uniform in D), confirming the target before proof investment.\n\
    \  Q2 lex<: any nearS0>=2 or c/S0>=1  ==> a tie-break-AGNOSTIC proof of\n\
    \     |c|<S0 is IMPOSSIBLE; the move-to-front discipline is load-bearing\n\
    \     and MUST appear in any proof (note's ~1.25*S0 overshoot claim).\n"
