(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Extended periodicity screen for SWRR from clean genesis.

    Empirically validates: SWRR is PERIODIC with period S0 = total_stake.
    That is, starting from clean genesis (all credits 0), after every
    block of S0 ticks the state returns to clean genesis.

    The narrow screen [sigma_csq_cycle_screen.ml] confirmed this on
    S0 in [3,30], D in [2,6] with identity + reverse tiebreaks
    (4166 trajectories, all clean).

    This driver pushes the envelope to:
      * S0 in [3, 100]
      * D in [2, 12]
      * Per-cell cap of ~50 randomly-sampled partitions (full enumeration
        explodes at larger S0+D)
      * FIVE tiebreaks (instead of 2):
          - identity:          a < b
          - reverse:           a > b
          - parity-then-id:    (a mod 2) < (b mod 2), tie -> a < b
          - random-perm:       a fixed pseudo-random permutation
                               of [0..D-1], seeded deterministically;
                               compares by the permuted ranks
          - proto-style:       history-dependent tick faithful to
                               [a2_sweep.ml]'s proto_tick (list order
                               mutates each tick; winner moves to head;
                               increment happens inside the fold).

    For each trajectory, walks n_total = 5*S0 ticks and checks at
    n = S0, 2*S0, ..., 5*S0 whether all credits are 0 (= state ==
    initial state, since stakes and ids never change).  Any
    counterexample is recorded with (S0, stakes, order, k).

    Reports per tiebreak:
      - partitions sampled
      - cycle boundaries checked
      - count of CEs (cycle boundary where some c != 0)
      - if any: minimal CE by S0 then by partition lex. *)

(* === Core SWRR model (transcribed from sigma_csq_cycle_screen.ml) ======== *)

type ds = { id : int; s : int; mutable c : int }

let total_stake st = List.fold_left (fun acc d -> acc + d.s) 0 st

let sum_csquared st = List.fold_left (fun acc d -> acc + d.c * d.c) 0 st

let credit_increment st =
  List.map (fun d -> { d with c = d.c + d.s }) st

(* Standard tick: pick winner by (max credit, tiebreak by [order_lt] on id)
   then decrement winner's credit by S0.  Order_lt is a strict total
   order on int ids: [order_lt a b] = true iff a should win ties over b. *)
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

(* === Proto-style history-dependent tick (mirrors a2_sweep.ml proto_tick) ==

   Differences from [tick]:
   - Increment happens INSIDE the fold (per-delegate, in iteration order).
   - Tie-break: the FIRST delegate encountered in iteration order with the
     post-increment maximum credit wins (strict > comparison, so later
     equal-credit candidates never displace the running best).
   - List order MUTATES each tick: winner-with-reduced-credit goes to the
     head, then non-winners in reverse iteration order.
   - Initial list order: REVERSE of `init stakes` (mirrors proto's
     `init_credit_list` built by prepending). *)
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

(* Initial state under proto-style: reverse of [init stakes]. *)
let init_proto (stakes : int list) : ds list = List.rev (init stakes)

(* === Tiebreak orderings ================================================== *)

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

(* Permutation cache, keyed by delegate count.  Computed deterministically
   from a fixed seed so the screen is reproducible. *)
let perm_seed = 0xC0DE_BEEF
let perm_cache : (int, int array) Hashtbl.t = Hashtbl.create 16

let get_perm (d : int) : int array =
  match Hashtbl.find_opt perm_cache d with
  | Some p -> p
  | None ->
      let st = Random.State.make [| perm_seed; d |] in
      let p = Array.init d (fun i -> i) in
      (* Fisher-Yates shuffle. *)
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
  | Proto ->
      (* Unused — proto has its own tick.  Provide a safe default. *)
      fun a b -> a < b

(* === Walk a single trajectory and record CEs ============================ *)

(* Walks [n_total] ticks; at every multiple of [period] (excluding 0),
   checks whether all credits are 0.  Returns [Some k] for the FIRST
   k where state != initial (i.e., Σc² != 0), or [None] if periodicity
   holds for all 5 cycle boundaries. *)
let walk_check_periodic ~(tb : tiebreak) ~(period : int) ~(n_total : int)
    (stakes : int list) : (int * int) option =
  let do_tick =
    match tb with
    | Proto -> proto_tick
    | _ ->
        let n_delegates = List.length stakes in
        let order_lt = order_lt_of tb ~n_delegates in
        fun st -> tick ~order_lt st
  in
  let st0 = match tb with Proto -> init_proto stakes | _ -> init stakes in
  let rec loop st n =
    if n > n_total then None
    else begin
      let on_boundary = n > 0 && n mod period = 0 in
      if on_boundary then begin
        let s2 = sum_csquared st in
        if s2 <> 0 then Some (n / period, s2)
        else
          match do_tick st with
          | None -> None
          | Some st' -> loop st' (n + 1)
      end else
        match do_tick st with
        | None -> None
        | Some st' -> loop st' (n + 1)
    end
  in
  loop st0 0

(* === Partition enumeration & sampling ==================================== *)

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

(* Sample at most [cap] partitions of [s0] into [d] positive parts.
   For small (s0, d) where the full set is <= cap, returns all.
   Otherwise draws [cap] random samples from the full enumeration with
   a deterministic seed. *)
let sampled_partitions ~cap ~s0 ~d : int list list =
  let all = partitions ~min_val:1 ~remaining:s0 ~slots:d in
  let n = List.length all in
  if n <= cap then all
  else begin
    let st = Random.State.make [| 0xDEADBEEF; s0; d |] in
    let arr = Array.of_list all in
    (* Fisher-Yates first [cap] picks. *)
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

(* === Main =============================================================== *)

let stakes_to_string stakes =
  "[" ^ String.concat ";" (List.map string_of_int stakes) ^ "]"

type ce = {
  ce_tb : tiebreak;
  ce_s0 : int;
  ce_stakes : int list;
  ce_k : int;
  ce_sigma_c2 : int;
}

type tb_stats = {
  mutable trajectories : int;
  mutable boundaries_checked : int;
  mutable ce_count : int;
  mutable ces : ce list;
}

let mk_tb_stats () =
  { trajectories = 0; boundaries_checked = 0; ce_count = 0; ces = [] }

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
                (match
                   walk_check_periodic ~tb ~period:s0 ~n_total stakes
                 with
                 | None ->
                     st.boundaries_checked <-
                       st.boundaries_checked + cycles_to_check
                 | Some (k, s2) ->
                     (* Periodicity failed at cycle k.  Record CE and
                        still count k visited boundaries. *)
                     st.boundaries_checked <- st.boundaries_checked + k;
                     st.ce_count <- st.ce_count + 1;
                     st.ces <-
                       {
                         ce_tb = tb;
                         ce_s0 = s0;
                         ce_stakes = stakes;
                         ce_k = k;
                         ce_sigma_c2 = s2;
                       }
                       :: st.ces))
              stats)
          parts
      end
    done
  done;
  let elapsed = Unix.gettimeofday () -. t0 in
  Printf.printf
    "==== SWRR periodicity screen (extended) ============================\n";
  Printf.printf
    "S0 in [%d, %d], D in [%d, %d], cap_per_cell=%d, cycles_checked=%d\n"
    s0_min s0_max d_min d_max cap_per_cell cycles_to_check;
  Printf.printf "Cells (S0,D) enumerated  : %d\n" !total_cells;
  Printf.printf "Partitions sampled total : %d\n" !total_partitions;
  Printf.printf "Tiebreaks tested         : %d (%s)\n"
    (List.length all_tbs)
    (String.concat ", " (List.map tiebreak_name all_tbs));
  Printf.printf "Wall time                : %.2f s\n" elapsed;
  Printf.printf "\n";
  Printf.printf "Per-tiebreak summary:\n";
  Printf.printf "  %-16s  %-12s  %-18s  %-8s\n"
    "tiebreak" "trajectories" "boundaries_checked" "CEs";
  let any_ce = ref false in
  List.iter
    (fun (tb, st) ->
      Printf.printf "  %-16s  %-12d  %-18d  %-8d\n"
        (tiebreak_name tb) st.trajectories st.boundaries_checked st.ce_count;
      if st.ce_count > 0 then any_ce := true)
    stats;
  Printf.printf "\n";
  if not !any_ce then
    Printf.printf
      "RESULT: periodicity HOLDS for all (S0, D, tiebreak) tested.\n"
  else begin
    Printf.printf "RESULT: periodicity FAILED — per-tiebreak minimal CEs:\n";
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
                    let c = compare a.ce_k b.ce_k in
                    if c <> 0 then c
                    else compare a.ce_stakes b.ce_stakes)
                ces
            in
            let mn = List.hd sorted in
            Printf.printf
              "  %-16s : S0=%d stakes=%s k=%d (n=%d) Σc²=%d  (total %d CEs)\n"
              (tiebreak_name tb) mn.ce_s0 (stakes_to_string mn.ce_stakes)
              mn.ce_k (mn.ce_k * mn.ce_s0) mn.ce_sigma_c2 st.ce_count)
      stats
  end;
  Printf.printf "\n";
  (* === Detail traces: a handful of representative trajectories ============ *)
  Printf.printf
    "=== Detail traces: Σc² at cycle boundaries n = k*S0 ================\n";
  let detail_trajs =
    [
      ([ 1; 2; 3; 4; 5 ], Identity, "F-04 minimal CE shape (S0=15, D=5)");
      ([ 7; 13; 17; 23 ], Identity, "distinct mid (S0=60, D=4)");
      ([ 3; 5; 7; 11; 13; 17; 19 ], Identity, "distinct large (S0=75, D=7)");
      ([ 2; 3; 5; 7; 11; 13; 17; 19; 23 ], Identity, "9-distinct (S0=100, D=9)");
      ([ 1; 1; 1; 1; 1; 1; 1; 1; 1; 1; 1; 1 ], Identity, "uniform D=12 (S0=12)");
      ([ 1; 2; 3; 4; 5 ], Proto, "F-04 shape under proto-style");
      ([ 7; 13; 17; 23 ], RandomPerm, "distinct mid under random-perm");
    ]
  in
  List.iter
    (fun (stakes, tb, label) ->
      let s0 = List.fold_left ( + ) 0 stakes in
      let n_total = cycles_to_check * s0 in
      let n_delegates = List.length stakes in
      let do_tick =
        match tb with
        | Proto -> proto_tick
        | _ ->
            let order_lt = order_lt_of tb ~n_delegates in
            fun st -> tick ~order_lt st
      in
      let st0 = match tb with Proto -> init_proto stakes | _ -> init stakes in
      Printf.printf "\n[%s] tb=%s stakes=%s S0=%d\n" label (tiebreak_name tb)
        (stakes_to_string stakes) s0;
      Printf.printf "  n=0   Σc²=%d   (initial)\n" (sum_csquared st0);
      let rec loop st n =
        if n > n_total then ()
        else if n > 0 && n mod s0 = 0 then begin
          Printf.printf "  n=%d  Σc²=%d  k=%d\n" n (sum_csquared st) (n / s0);
          match do_tick st with
          | None -> ()
          | Some st' -> loop st' (n + 1)
        end else
          match do_tick st with
          | None -> ()
          | Some st' -> loop st' (n + 1)
      in
      loop st0 0)
    detail_trajs
