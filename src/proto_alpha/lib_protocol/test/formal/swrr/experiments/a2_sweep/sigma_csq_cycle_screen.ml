(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Cycle-level screen for amortized Sigma_c^2 Lyapunov candidates.

    Per-tick Hypothesis [sigma_csq_sublevel_set] (F-04) was empirically
    REFUTED by [sigma_csq_b_signcond_screen.ml] (3561 (A)-violations at
    distinct_stakes / 11350 high-regime ticks).  The per-tick form
    Delta(Sigma_c^2) <= 0 in high regime is FALSE on reachable states.

    This screen asks the weaker question: does Sigma_c^2 (or a related
    Lyapunov) satisfy CYCLE-level monotonicity / boundedness / contraction
    across period P?  If yes, an amortized closure path for F-04 is
    viable: prove Sigma_c^2(state_at_step (k+1)*P) <= rho * Sigma_c^2
    (state_at_step k*P) + C, which by iteration gives the global bound
    Sigma_c^2 <= C/(1-rho).

    For each adversarial trajectory, records Sigma_c^2 (and B = sum_cross_cs)
    at n = 0, P, 2*P, ..., k*P for period candidates
      P_1 = D                       (one round per delegate)
      P_2 = S0                      (one "stake unit" per period)
      P_3 = 2 * S0
      P_4 = 5 * S0
      P_5 = 10 * S0                 (mainnet R = 10800; here ~100-300)

    Reports per (precondition filter, period) pair:
      - max cycle-to-cycle increase in Sigma_c^2 (positive = bad signal)
      - max cycle-to-cycle decrease (negative = good signal)
      - max Sigma_c^2 ever observed at a cycle boundary
      - min Sigma_c^2 ever observed at a cycle boundary
      - count of (k -> k+1) transitions where Sigma_c^2 strictly INCREASED
        (= violations of cycle-boundary monotonicity)

    Also reports a "contraction screen" at the strongest filter
    (distinct_stakes): for the [1;2;3;4;5] CE trajectory and a few other
    interesting ones, print the full Sigma_c^2(k*P) sequence so the
    reader can eyeball whether it is monotone, bounded, oscillating, or
    growing.

    Adversarial axes mirror the prior screens:
      * S0 in [3, 30]
      * D in [2, 6]
      * Stake compositions: all non-decreasing multisets summing to S0
      * Tie-break orders: identity and reverse
      * Trajectory length: max(5 * largest_period, 500) ticks per
        trajectory so each period sees at least ~5 cycle boundaries. *)

type ds = { id : int; s : int; mutable c : int }

let total_stake st = List.fold_left (fun acc d -> acc + d.s) 0 st

let sum_csquared st = List.fold_left (fun acc d -> acc + d.c * d.c) 0 st

let sum_cross_cs st = List.fold_left (fun acc d -> acc + d.c * d.s) 0 st

let credit_increment st =
  List.map (fun d -> { d with c = d.c + d.s }) st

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

let tick ~order_lt (st : ds list) : (int * ds list) option =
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
      Some (w, st')

let init (stakes : int list) : ds list =
  List.mapi (fun i s -> { id = i; s; c = 0 }) stakes

(* Cycle-boundary statistics per (filter, period). *)
type cycle_stats = {
  mutable n_boundaries : int;       (* total k*P checkpoints visited *)
  mutable n_transitions : int;      (* total (k -> k+1) transitions *)
  mutable n_increases : int;        (* Sigma_c^2(k+1) > Sigma_c^2(k) *)
  mutable max_inc : int;            (* max Sigma_c^2(k+1) - Sigma_c^2(k) *)
  mutable max_dec : int;            (* max Sigma_c^2(k) - Sigma_c^2(k+1) *)
  mutable max_sigma_c2 : int;       (* max Sigma_c^2 at any cycle boundary *)
  mutable min_sigma_c2 : int;       (* min Sigma_c^2 at any cycle boundary *)
  mutable n_b_neg : int;            (* count of cycle boundaries with B<0 *)
  mutable n_b_pos : int;            (* count with B>0 *)
  mutable n_b_zero : int;           (* count with B=0 *)
}

let mk_cycle_stats () = {
  n_boundaries = 0; n_transitions = 0; n_increases = 0;
  max_inc = 0; max_dec = 0; max_sigma_c2 = 0; min_sigma_c2 = max_int;
  n_b_neg = 0; n_b_pos = 0; n_b_zero = 0;
}

(* Walk a trajectory for [n_total] ticks, recording Sigma_c^2 and B at
   indices 0, P, 2*P, ...  Update stats.cycle_stats in place. *)
let walk_with_period ~order_lt ~(period : int) ~(n_total : int)
    (stakes : int list) (stats : cycle_stats) : unit =
  let st0 = init stakes in
  let rec loop st n prev_sigma_c2_opt =
    if n > n_total then ()
    else begin
      let on_boundary = n mod period = 0 in
      if on_boundary then begin
        let s = sum_csquared st in
        let b = sum_cross_cs st in
        stats.n_boundaries <- stats.n_boundaries + 1;
        if s > stats.max_sigma_c2 then stats.max_sigma_c2 <- s;
        if s < stats.min_sigma_c2 then stats.min_sigma_c2 <- s;
        if b > 0 then stats.n_b_pos <- stats.n_b_pos + 1
        else if b < 0 then stats.n_b_neg <- stats.n_b_neg + 1
        else stats.n_b_zero <- stats.n_b_zero + 1;
        (match prev_sigma_c2_opt with
         | Some prev ->
             stats.n_transitions <- stats.n_transitions + 1;
             let delta = s - prev in
             if delta > 0 then begin
               stats.n_increases <- stats.n_increases + 1;
               if delta > stats.max_inc then stats.max_inc <- delta
             end else if delta < 0 then begin
               if -delta > stats.max_dec then stats.max_dec <- -delta
             end
         | None -> ());
        let next_prev = Some s in
        match tick ~order_lt st with
        | None -> ()
        | Some (_w, st') -> loop st' (n + 1) next_prev
      end else
        match tick ~order_lt st with
        | None -> ()
        | Some (_w, st') -> loop st' (n + 1) prev_sigma_c2_opt
    end
  in
  loop st0 0 None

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

let max_stake_third stakes s0 =
  List.for_all (fun s -> 3 * s <= s0) stakes

let multiplicity_bound stakes s0 =
  List.for_all
    (fun s ->
      let mult = List.fold_left (fun a v -> if v = s then a + 1 else a) 0 stakes in
      3 * mult * s <= s0)
    stakes

let distinct_stakes stakes =
  let sorted = List.sort compare stakes in
  let rec check = function
    | [] | [_] -> true
    | a :: (b :: _ as rest) -> a <> b && check rest
  in
  check sorted

let stakes_to_string stakes =
  "[" ^ String.concat ";" (List.map string_of_int stakes) ^ "]"

(* Detailed trace: record Sigma_c^2 at every cycle boundary for one
   trajectory and print the sequence.  Used for eyeball inspection of
   the contraction pattern at the F-04 minimal CE. *)
let trace_boundaries ~order_lt ~(period : int) ~(n_total : int)
    (stakes : int list) : (int * int * int) list =
  (* Returns list of (n, Sigma_c^2, B) at cycle boundaries. *)
  let st0 = init stakes in
  let acc = ref [] in
  let rec loop st n =
    if n > n_total then ()
    else begin
      if n mod period = 0 then
        acc := (n, sum_csquared st, sum_cross_cs st) :: !acc;
      match tick ~order_lt st with
      | None -> ()
      | Some (_w, st') -> loop st' (n + 1)
    end
  in
  loop st0 0;
  List.rev !acc

(* === Main =============================================================== *)

let () =
  let s0_min = 3 in
  let s0_max = 30 in
  let d_min = 2 in
  let d_max = 6 in
  (* Need enough ticks to see ~10 boundaries at each P.  Largest period
     is 10*S0_max = 300; use 5x that = 1500 ticks per trajectory. *)
  let n_total = 1500 in
  (* Per-(filter, period) cycle stats.  Filters: 0=max_stake_third,
     1=multiplicity, 2=distinct. *)
  let n_filters = 3 in
  let filter_names = [| "max_stake_third"; "multiplicity_bound"; "distinct_stakes" |] in
  let period_labels =
    [| "P = D";
       "P = S0";
       "P = 2*S0";
       "P = 5*S0";
       "P = 10*S0" |]
  in
  let n_periods = Array.length period_labels in
  let all_stats =
    Array.init n_filters (fun _ -> Array.init n_periods (fun _ -> mk_cycle_stats ()))
  in
  let total_partitions = ref 0 in
  let pass_third = ref 0 in
  let pass_mult = ref 0 in
  let pass_distinct = ref 0 in
  let total_runs = ref 0 in
  for s0 = s0_min to s0_max do
    for d = d_min to d_max do
      let parts = partitions ~min_val:1 ~remaining:s0 ~slots:d in
      let periods =
        [| d; s0; 2 * s0; 5 * s0; 10 * s0 |]
      in
      List.iter
        (fun stakes ->
          incr total_partitions;
          let ok_third = max_stake_third stakes s0 in
          let ok_mult = ok_third && multiplicity_bound stakes s0 in
          let ok_distinct = ok_mult && distinct_stakes stakes in
          if ok_third then incr pass_third;
          if ok_mult then incr pass_mult;
          if ok_distinct then incr pass_distinct;
          if ok_third then begin
            let orders =
              [
                ("identity", (fun a b -> a < b));
                ("reverse",  (fun a b -> a > b));
              ]
            in
            List.iter
              (fun (_name, order_lt) ->
                incr total_runs;
                for pi = 0 to n_periods - 1 do
                  let p = periods.(pi) in
                  walk_with_period ~order_lt ~period:p ~n_total stakes
                    all_stats.(0).(pi);
                  if ok_mult then
                    walk_with_period ~order_lt ~period:p ~n_total stakes
                      all_stats.(1).(pi);
                  if ok_distinct then
                    walk_with_period ~order_lt ~period:p ~n_total stakes
                      all_stats.(2).(pi)
                done)
              orders
          end)
        parts
    done
  done;
  Printf.printf
    "sigma_csq cycle-boundary screen (amortized Lyapunov family)\n";
  Printf.printf "S0 in [%d, %d], D in [%d, %d], n_total per traj = %d\n"
    s0_min s0_max d_min d_max n_total;
  Printf.printf "Partitions enumerated: %d\n" !total_partitions;
  Printf.printf "  pass max_stake_third  : %d\n" !pass_third;
  Printf.printf "  pass multiplicity_bound: %d\n" !pass_mult;
  Printf.printf "  pass distinct_stakes  : %d\n" !pass_distinct;
  Printf.printf "Trajectories run: %d\n" !total_runs;
  Printf.printf "\n";
  for fi = 0 to n_filters - 1 do
    Printf.printf
      "=== filter: %s =====================================================\n"
      filter_names.(fi);
    Printf.printf
      "  %-12s  %-10s  %-12s  %-12s  %-12s  %-10s  %-10s  %-15s  %-15s\n"
      "period" "boundaries" "transitions" "n_inc(viol)" "frac_inc"
      "max_inc" "max_dec" "B<0 / B>0 / =0" "min/max Σc²";
    for pi = 0 to n_periods - 1 do
      let s = all_stats.(fi).(pi) in
      let frac_inc =
        if s.n_transitions = 0 then 0.0
        else float_of_int s.n_increases /. float_of_int s.n_transitions
      in
      Printf.printf
        "  %-12s  %-10d  %-12d  %-12d  %-12.3f  %-10d  %-10d  %-15s  %-15s\n"
        period_labels.(pi) s.n_boundaries s.n_transitions s.n_increases
        frac_inc s.max_inc s.max_dec
        (Printf.sprintf "%d / %d / %d" s.n_b_neg s.n_b_pos s.n_b_zero)
        (Printf.sprintf "%d / %d"
           (if s.min_sigma_c2 = max_int then 0 else s.min_sigma_c2)
           s.max_sigma_c2)
    done;
    Printf.printf "\n"
  done;
  (* === Detail traces at the F-04 minimal CE and a few neighbours ===== *)
  Printf.printf
    "=== Detail traces (distinct_stakes filter, identity tiebreak) =========\n";
  let detail_trajs =
    [
      ([1;2;3;4;5], "F-04 minimal CE (S0=15, D=5)");
      ([1;2;3;4;5;6], "S0=21, D=6 distinct");
      ([1;2;3;4], "S0=10, D=4 distinct");
      ([2;3;5;7], "S0=17, D=4 distinct (semi-uniform)");
    ]
  in
  List.iter
    (fun (stakes, label) ->
      let s0 = List.fold_left (+) 0 stakes in
      Printf.printf "\n[%s] stakes=%s S0=%d\n" label
        (stakes_to_string stakes) s0;
      let order_lt = fun a b -> a < b in
      List.iter
        (fun p ->
          let trace = trace_boundaries ~order_lt ~period:p ~n_total:(20 * p)
              stakes in
          Printf.printf "  P=%d (first %d boundaries):\n" p (List.length trace);
          List.iter
            (fun (n, sigma_c2, b) ->
              Printf.printf "    n=%d  Sigma_c^2=%d  B=%d\n" n sigma_c2 b)
            trace)
        [ s0; 2 * s0; 5 * s0 ])
    detail_trajs
