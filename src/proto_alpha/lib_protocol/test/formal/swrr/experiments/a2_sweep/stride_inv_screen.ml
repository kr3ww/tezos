(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Adversarial screen for the Waldspurger stride-INV invariant on SWRR.

    Candidate invariant (in SWRR coordinates, via Nemkovych on
    Waldspurger & Weihl 1995 stride scheduling's pairwise relative
    error bound `|k_i·t_j − k_j·t_i| ≤ t_i + t_j`):

      stride_inv(st) :=
        forall i j in st, |c_i·s_j − c_j·s_i| ≤ S0·(s_i + s_j)

    Empirical sanity (pre-2026-05-23 quick check noted in F-05): held
    at S0 in [3, 30], D in [2, 6], identity + reverse / 0 CEs.

    This driver extends the screen adversarially per
    [[feedback-sweep-range-adversarial]]:
      * S0 in [3, 100]
      * D in [2, 12]
      * Per-cell cap of 50 randomly-sampled partitions
      * FIVE tiebreaks: identity, reverse, parity-then-id, random-perm
        (Fisher-Yates with fixed seed), proto-style (history-dependent
        winner-to-head, faithful to a2_sweep.ml's proto_tick).
      * Per-tick check (not per-cycle): the invariant is supposed to be
        preserved at EVERY tick, so screening only at boundaries would
        hide intra-cycle violations.
      * 5*S0 ticks per trajectory.

    Output: per-tiebreak count of trajectories, ticks checked, CE count,
    and minimal CE (by S0 then partition lex) if any.

    Pure OCaml; no extracted-model dependency.  Build per [dune] header
    instructions or directly:

      opam exec -- ocamlfind ocamlopt -package unix -linkpkg \
        stride_inv_screen.ml -o stride_inv_screen *)

(* === Core SWRR model (transcribed from sigma_csq_cycle_screen_extended) == *)

type ds = { id : int; s : int; mutable c : int }

let total_stake st = List.fold_left (fun acc d -> acc + d.s) 0 st

let credit_increment st = List.map (fun d -> { d with c = d.c + d.s }) st

let pick_winner ~(order_lt : int -> int -> bool) (st : ds list) : int option =
  match st with
  | [] -> None
  | d :: rest ->
      let cur =
        List.fold_left
          (fun cur d' ->
            if d'.c > cur.c then d'
            else if d'.c = cur.c && order_lt d'.id cur.id then d'
            else cur)
          d rest
      in
      Some cur.id

let tick ~order_lt (st : ds list) : ds list option =
  let st_ci = credit_increment st in
  let s0 = total_stake st_ci in
  match pick_winner ~order_lt st_ci with
  | None -> None
  | Some w ->
      let st' =
        List.map
          (fun d -> if d.id = w then { d with c = d.c - s0 } else d)
          st_ci
      in
      Some st'

let init (stakes : int list) : ds list =
  List.mapi (fun i s -> { id = i; s; c = 0 }) stakes

(* === Proto-style history-dependent tick ================================ *)

let proto_tick (state : ds list) : ds list option =
  match state with
  | [] -> None
  | _ ->
      let s0 = total_stake state in
      let best_opt, updated =
        List.fold_left
          (fun (best_opt, updated) d ->
            let new_d = { d with c = d.c + d.s } in
            match best_opt with
            | None -> (Some new_d, updated)
            | Some prev_best when new_d.c > prev_best.c ->
                (Some new_d, prev_best :: updated)
            | Some _ -> (best_opt, new_d :: updated))
          (None, [])
          state
      in
      match best_opt with
      | None -> None
      | Some best ->
          let winner_with_reduced = { best with c = best.c - s0 } in
          Some (winner_with_reduced :: updated)

let init_proto (stakes : int list) : ds list = List.rev (init stakes)

(* === Tiebreak orderings ================================================ *)

type tiebreak =
  | Identity
  | Reverse
  | ParityThenId
  | RandomPerm
  | Proto

let tiebreak_name = function
  | Identity -> "identity"
  | Reverse -> "reverse"
  | ParityThenId -> "parity-then-id"
  | RandomPerm -> "random-perm"
  | Proto -> "proto-style"

let perm_seed = 0xC0DE_BEEF
let perm_cache : (int, int array) Hashtbl.t = Hashtbl.create 16

let get_perm (d : int) : int array =
  match Hashtbl.find_opt perm_cache d with
  | Some p -> p
  | None ->
      let st = Random.State.make [| perm_seed; d |] in
      let p = Array.init d (fun i -> i) in
      for i = d - 1 downto 1 do
        let j = Random.State.int st (i + 1) in
        let tmp = p.(i) in
        p.(i) <- p.(j);
        p.(j) <- tmp
      done;
      Hashtbl.add perm_cache d p;
      p

let order_lt_of (tb : tiebreak) ~(n_delegates : int) : int -> int -> bool =
  match tb with
  | Identity -> fun a b -> a < b
  | Reverse -> fun a b -> a > b
  | ParityThenId ->
      fun a b ->
        let pa = a mod 2 and pb = b mod 2 in
        if pa <> pb then pa < pb else a < b
  | RandomPerm ->
      let perm = get_perm n_delegates in
      let rank i =
        if i >= 0 && i < Array.length perm then perm.(i) else i
      in
      fun a b -> rank a < rank b
  | Proto -> fun a b -> a < b

(* === Stride invariant check ============================================ *)

(* INV(st) := forall i j in st, |c_i·s_j − c_j·s_i| <= S0·(s_i + s_j).
   Returns [None] if INV holds; otherwise [Some (i, j, lhs, rhs)] for the
   first violating pair found (state list order). *)
let stride_inv_check (st : ds list) : (int * int * int * int) option =
  let s0 = total_stake st in
  let arr = Array.of_list st in
  let n = Array.length arr in
  let exception Found of int * int * int * int in
  try
    for i = 0 to n - 1 do
      for j = i + 1 to n - 1 do
        let di = arr.(i) and dj = arr.(j) in
        let lhs = abs ((di.c * dj.s) - (dj.c * di.s)) in
        let rhs = s0 * (di.s + dj.s) in
        if lhs > rhs then raise (Found (di.id, dj.id, lhs, rhs))
      done
    done;
    None
  with Found (i, j, lhs, rhs) -> Some (i, j, lhs, rhs)

(* === Walk a single trajectory =========================================== *)

type ce = {
  ce_tb : tiebreak;
  ce_s0 : int;
  ce_stakes : int list;
  ce_n : int;
  ce_i : int;
  ce_j : int;
  ce_lhs : int;
  ce_rhs : int;
  ce_credits : (int * int) list;  (* (id, c) snapshot for traceability *)
}

(* Walk [n_total] ticks; check stride_inv at every tick (including n=0).
   Returns [Some ce] for the first violation, or [None] if clean.

   Optimisation: we also accept [order_lt] = None for proto-style and
   dispatch the tick accordingly. *)
let walk_check_stride_inv ~(tb : tiebreak) ~(n_total : int)
    (stakes : int list) : ce option =
  let do_tick =
    match tb with
    | Proto -> proto_tick
    | _ ->
        let n_delegates = List.length stakes in
        let order_lt = order_lt_of tb ~n_delegates in
        fun st -> tick ~order_lt st
  in
  let st0 = match tb with Proto -> init_proto stakes | _ -> init stakes in
  let s0 = total_stake st0 in
  let snapshot st = List.map (fun d -> (d.id, d.c)) st in
  let rec loop st n =
    match stride_inv_check st with
    | Some (i, j, lhs, rhs) ->
        Some
          {
            ce_tb = tb;
            ce_s0 = s0;
            ce_stakes = stakes;
            ce_n = n;
            ce_i = i;
            ce_j = j;
            ce_lhs = lhs;
            ce_rhs = rhs;
            ce_credits = snapshot st;
          }
    | None ->
        if n >= n_total then None
        else
          match do_tick st with
          | None -> None
          | Some st' -> loop st' (n + 1)
  in
  loop st0 0

(* === Partition enumeration & sampling ================================= *)

let rec partitions ~(min_val : int) ~(remaining : int) ~(slots : int) :
    int list list =
  if slots = 0 then if remaining = 0 then [ [] ] else []
  else if remaining < min_val * slots then []
  else
    let max_v = remaining / slots in
    let rec go v acc =
      if v > max_v then List.rev acc
      else
        let tails =
          partitions ~min_val:v ~remaining:(remaining - v) ~slots:(slots - 1)
        in
        let extended = List.map (fun rest -> v :: rest) tails in
        go (v + 1) (List.rev_append extended acc)
    in
    go min_val []

let sampled_partitions ~cap ~s0 ~d : int list list =
  let all = partitions ~min_val:1 ~remaining:s0 ~slots:d in
  let n = List.length all in
  if n <= cap then all
  else begin
    let st = Random.State.make [| 0xDEADBEEF; s0; d |] in
    let arr = Array.of_list all in
    let m = Array.length arr in
    for i = 0 to cap - 1 do
      let j = i + Random.State.int st (m - i) in
      let tmp = arr.(i) in
      arr.(i) <- arr.(j);
      arr.(j) <- tmp
    done;
    let out = ref [] in
    for i = cap - 1 downto 0 do
      out := arr.(i) :: !out
    done;
    !out
  end

(* === Main ============================================================== *)

let stakes_to_string stakes =
  "[" ^ String.concat ";" (List.map string_of_int stakes) ^ "]"

let credits_to_string (cs : (int * int) list) : string =
  "["
  ^ String.concat ";"
      (List.map (fun (i, c) -> Printf.sprintf "d_%d=%d" i c) cs)
  ^ "]"

type tb_stats = {
  mutable trajectories : int;
  mutable ticks_checked : int;
  mutable ce_count : int;
  mutable ces : ce list;
}

let mk_tb_stats () =
  { trajectories = 0; ticks_checked = 0; ce_count = 0; ces = [] }

let () =
  let s0_min = 3 in
  let s0_max = 100 in
  let d_min = 2 in
  let d_max = 12 in
  let cap_per_cell = 50 in
  let cycles_to_check = 5 in
  let all_tbs = [ Identity; Reverse; ParityThenId; RandomPerm; Proto ] in
  let stats = List.map (fun tb -> (tb, mk_tb_stats ())) all_tbs in
  let total_partitions = ref 0 in
  let total_cells = ref 0 in
  let t0 = Unix.gettimeofday () in
  for s0 = s0_min to s0_max do
    for d = d_min to d_max do
      if d <= s0 then begin
        incr total_cells;
        let parts = sampled_partitions ~cap:cap_per_cell ~s0 ~d in
        List.iter
          (fun stakes ->
            incr total_partitions;
            let n_total = cycles_to_check * s0 in
            List.iter
              (fun (tb, st) ->
                st.trajectories <- st.trajectories + 1;
                (match walk_check_stride_inv ~tb ~n_total stakes with
                 | None ->
                     st.ticks_checked <-
                       st.ticks_checked + n_total + 1
                 | Some ce ->
                     st.ticks_checked <- st.ticks_checked + ce.ce_n + 1;
                     st.ce_count <- st.ce_count + 1;
                     st.ces <- ce :: st.ces))
              stats)
          parts
      end
    done
  done;
  let elapsed = Unix.gettimeofday () -. t0 in
  Printf.printf
    "==== SWRR stride-INV adversarial screen =============================\n";
  Printf.printf
    "Invariant: forall i j, |c_i·s_j − c_j·s_i| <= S0·(s_i + s_j)\n";
  Printf.printf
    "S0 in [%d, %d], D in [%d, %d], cap_per_cell=%d, cycles=%d (per-tick check)\n"
    s0_min s0_max d_min d_max cap_per_cell cycles_to_check;
  Printf.printf "Cells (S0,D) enumerated  : %d\n" !total_cells;
  Printf.printf "Partitions sampled total : %d\n" !total_partitions;
  Printf.printf "Tiebreaks tested         : %d (%s)\n"
    (List.length all_tbs)
    (String.concat ", " (List.map tiebreak_name all_tbs));
  Printf.printf "Wall time                : %.2f s\n" elapsed;
  Printf.printf "\n";
  Printf.printf "Per-tiebreak summary:\n";
  Printf.printf "  %-16s  %-12s  %-14s  %-8s\n"
    "tiebreak" "trajectories" "ticks_checked" "CEs";
  let any_ce = ref false in
  List.iter
    (fun (tb, st) ->
      Printf.printf "  %-16s  %-12d  %-14d  %-8d\n"
        (tiebreak_name tb) st.trajectories st.ticks_checked st.ce_count;
      if st.ce_count > 0 then any_ce := true)
    stats;
  Printf.printf "\n";
  if not !any_ce then
    Printf.printf
      "RESULT: stride-INV HOLDS for all (S0, D, tiebreak) at every tick.\n"
  else begin
    Printf.printf "RESULT: stride-INV FAILED — per-tiebreak minimal CEs:\n";
    List.iter
      (fun (tb, st) ->
        match st.ces with
        | [] -> ()
        | ces ->
            let sorted =
              List.sort
                (fun a b ->
                  let c = compare a.ce_s0 b.ce_s0 in
                  if c <> 0 then c
                  else
                    let c = compare a.ce_n b.ce_n in
                    if c <> 0 then c
                    else compare a.ce_stakes b.ce_stakes)
                ces
            in
            let mn = List.hd sorted in
            Printf.printf
              "  %-16s : S0=%d stakes=%s n=%d  pair(d_%d, d_%d)  |·|=%d > S0·(s_i+s_j)=%d\n"
              (tiebreak_name tb) mn.ce_s0
              (stakes_to_string mn.ce_stakes) mn.ce_n
              mn.ce_i mn.ce_j mn.ce_lhs mn.ce_rhs;
            Printf.printf "       credits = %s   (total %d CEs)\n"
              (credits_to_string mn.ce_credits) st.ce_count)
      stats
  end
