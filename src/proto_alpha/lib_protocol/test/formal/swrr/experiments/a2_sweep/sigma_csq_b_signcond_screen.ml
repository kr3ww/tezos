(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Per-tick conditional screen for the Sigma_c^2 sub-level-set
    Hypothesis [sigma_csq_sublevel_set] (F-04) and its in-file
    closure-target intermediary (per-tick conditional B <= 0).

    The Hypothesis at [theories/PhiABound.v:600] states:

        wf_state st  ->  max_stake_third_bound st  ->  sum_credits st = 0
     -> 2 * sum_csquared st >= total_stake st * total_stake st
     -> tick order st = Some (w, st')
     -> sum_csquared st' <= sum_csquared st.

    The in-file closure path (theories/PhiABound.v:1063) routes through

        sum_cross_cs_nonpos_high_csq :
          is_valid_cycle_entry order st_entry ->
          clean_genesis_at st_entry ->
          reachable_in_cycle order st_entry st ->
          2 * sum_csquared st >= total_stake st_entry ^ 2
       -> sum_cross_cs st <= 0.

    The cumulative directional form (R-01 in
    [findings/DIVERGENCE_FINDINGS.md]) was empirically refuted on
    2026-05-23 by [stake_weighted_p1_screen.ml] (10783 violations across
    distinct-stake compositions, ~9.7% of ticks).  R-01 was the
    cumulative directional shape on B; this driver tests the strictly
    weaker per-tick CONDITIONAL form B(st) <= 0 only on states where
    2 * Sigma_c^2(st) >= S0^2.

    Two independent signals reported per precondition filter:

      (A) Direct Hypothesis check.  At every reachable pre-tick state
          satisfying 2 * Sigma_c^2 >= S0^2, does the tick weakly decrease
          Sigma_c^2?  A violation here REFUTES F-04 directly.

      (B) In-file closure-target check.  At every reachable pre-tick state
          satisfying 2 * Sigma_c^2 >= S0^2, is B = Sigma c_d * s_d <= 0?
          A violation here only refutes the in-file closure plan; F-04
          could still hold via a non-B chain.

    Adversarial axes mirror [stake_weighted_p1_screen.ml]:

      * S0 in [3, 30]
      * D in [2, 6]
      * Stake compositions: all non-decreasing multisets summing to S0
      * Tie-break orders: identity (asc id) and reverse (desc id)
      * Trajectory length n in [1, 80] ticks from clean genesis
      * Precondition filters: max_stake_third, multiplicity_bound,
        distinct_stakes

    Pure OCaml; no extracted-model dependency (same as
    stake_weighted_p1_screen.ml).  Build via the same ocamlfind chain
    documented in [dune]. *)

type ds = { id : int; s : int; mutable c : int }

let total_stake st = List.fold_left (fun acc d -> acc + d.s) 0 st

let sum_csquared st = List.fold_left (fun acc d -> acc + d.c * d.c) 0 st

let sum_cross_cs st = List.fold_left (fun acc d -> acc + d.c * d.s) 0 st

let credit_increment st =
  List.map (fun d -> { d with c = d.c + d.s }) st

(* pick_winner: argmax credit, tie-break by [order_lt id_a id_b]
   = true means id_a strictly precedes id_b. *)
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

(* Violation record: tagged by which check fired.  Carries the pre-tick
   state's stakes (the S0 = sum), tick index n, tie-break order name,
   Sigma_c^2(st), B(st), and (for A-violations) the post-tick
   Sigma_c^2(st'). *)
type viol_kind = A_Hypothesis | B_Closure_target

type viol = {
  kind : viol_kind;
  order : string;
  stakes : int list;
  n : int;
  sigma_c2 : int;
  b : int;
  sigma_c2_post : int;
  s0 : int;
}

let pp_viol_kind = function
  | A_Hypothesis -> "(A) Hypothesis Delta>0"
  | B_Closure_target -> "(B) B>0 in high-Sigma_c^2"

let stakes_to_string stakes =
  "[" ^ String.concat ";" (List.map string_of_int stakes) ^ "]"

(* Run a trajectory and collect violations at every pre-tick state where
   2 * Sigma_c^2(st) >= S0^2.  The (A) check evaluates the Hypothesis
   directly; the (B) check evaluates the closure-target intermediary. *)
let run_trajectory ~order_lt ~order_name (stakes : int list) ~(max_n : int)
    ~(viol_a : viol list ref) ~(viol_b : viol list ref) : unit =
  let st_entry = init stakes in
  let s0 = total_stake st_entry in
  let s0_sq = s0 * s0 in
  let rec loop st n =
    if n > max_n then ()
    else
      let sigma_c2_pre = sum_csquared st in
      let b_pre = sum_cross_cs st in
      let high_regime = 2 * sigma_c2_pre >= s0_sq in
      match tick ~order_lt st with
      | None -> ()
      | Some (_winner, st') ->
          let sigma_c2_post = sum_csquared st' in
          if high_regime then begin
            (* (A) Direct Hypothesis check. *)
            if sigma_c2_post > sigma_c2_pre then
              viol_a :=
                {
                  kind = A_Hypothesis;
                  order = order_name;
                  stakes;
                  n;
                  sigma_c2 = sigma_c2_pre;
                  b = b_pre;
                  sigma_c2_post;
                  s0;
                }
                :: !viol_a;
            (* (B) Closure-target check: B > 0 in high-Sigma_c^2. *)
            if b_pre > 0 then
              viol_b :=
                {
                  kind = B_Closure_target;
                  order = order_name;
                  stakes;
                  n;
                  sigma_c2 = sigma_c2_pre;
                  b = b_pre;
                  sigma_c2_post;
                  s0;
                }
                :: !viol_b
          end;
          loop st' (n + 1)
  in
  loop st_entry 1

(* Enumerate non-decreasing stake multisets of [slots] parts summing to
   [remaining], each part >= [min_val]. *)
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

(* === Main =============================================================== *)

let () =
  let s0_min = 3 in
  let s0_max = 30 in
  let d_min = 2 in
  let d_max = 6 in
  let max_n = 80 in
  let viol_a_third = ref [] in
  let viol_a_mult = ref [] in
  let viol_a_distinct = ref [] in
  let viol_b_third = ref [] in
  let viol_b_mult = ref [] in
  let viol_b_distinct = ref [] in
  let total_partitions = ref 0 in
  let pass_max_third = ref 0 in
  let pass_multiplicity = ref 0 in
  let pass_distinct = ref 0 in
  let total_runs = ref 0 in
  let total_ticks_third = ref 0 in
  let total_ticks_mult = ref 0 in
  let total_ticks_distinct = ref 0 in
  let high_ticks_third = ref 0 in
  let high_ticks_mult = ref 0 in
  let high_ticks_distinct = ref 0 in
  (* Threshold-sweep counters for the strongest filter (distinct_stakes):
     at thresholds K = S0^2/2 (current Hypothesis), S0^2, 2*S0^2 (and any
     intermediate stratum), count high-regime ticks and (A)-violations.
     Helps locate the SMALLEST K for which the Hypothesis appears to
     survive empirically. *)
  let thresh_high = Array.make 5 0 in  (* indices match thresh_labels below *)
  let thresh_a_viol = Array.make 5 0 in
  let thresh_b_viol = Array.make 5 0 in
  let thresh_labels =
    [| "Sigma_c2 >= 0.50 * S0^2  (current)";
       "Sigma_c2 >= 0.75 * S0^2";
       "Sigma_c2 >= 1.00 * S0^2";
       "Sigma_c2 >= 1.50 * S0^2";
       "Sigma_c2 >= 2.00 * S0^2" |]
  in
  (* Index i: predicate is thresh_den[i] * Sigma_c^2 >= thresh_num[i] * S0^2.
     Effective threshold = thresh_num[i] / thresh_den[i] * S0^2. *)
  let thresh_num = [| 1; 3; 1; 3; 2 |] in
  let thresh_den = [| 2; 4; 1; 2; 1 |] in
  let max_sigma_c2_seen = ref 0 in
  let max_sigma_c2_over_s02 = ref 0.0 in
  (* Counter trajectory: same as run_trajectory but only tallies counts;
     used to populate the high-regime denominators per filter.  When
     [thresh_sweep] is true, additionally tally per-threshold totals
     and violations into the shared thresh_* arrays. *)
  let count_trajectory ~order_lt (stakes : int list) ~total_ticks
      ~high_ticks ~thresh_sweep : unit =
    let st_entry = init stakes in
    let s0 = total_stake st_entry in
    let s0_sq = s0 * s0 in
    let rec loop st n =
      if n > max_n then ()
      else
        let sigma_c2_pre = sum_csquared st in
        let b_pre = sum_cross_cs st in
        if 2 * sigma_c2_pre >= s0_sq then incr high_ticks;
        incr total_ticks;
        if thresh_sweep then begin
          if sigma_c2_pre > !max_sigma_c2_seen then begin
            max_sigma_c2_seen := sigma_c2_pre;
            max_sigma_c2_over_s02 :=
              float_of_int sigma_c2_pre /. float_of_int s0_sq
          end;
          for i = 0 to Array.length thresh_labels - 1 do
            (* Predicate: thresh_den[i] * Sigma_c2 >= thresh_num[i] * S0^2. *)
            if thresh_den.(i) * sigma_c2_pre >= thresh_num.(i) * s0_sq then begin
              thresh_high.(i) <- thresh_high.(i) + 1;
              (* Need post-tick for (A)-violation check at this threshold. *)
              (match tick ~order_lt st with
               | None -> ()
               | Some (_w, st') ->
                   let sigma_c2_post = sum_csquared st' in
                   if sigma_c2_post > sigma_c2_pre then
                     thresh_a_viol.(i) <- thresh_a_viol.(i) + 1;
                   if b_pre > 0 then
                     thresh_b_viol.(i) <- thresh_b_viol.(i) + 1)
            end
          done
        end;
        match tick ~order_lt st with
        | None -> ()
        | Some (_w, st') -> loop st' (n + 1)
    in
    loop st_entry 1
  in
  for s0 = s0_min to s0_max do
    for d = d_min to d_max do
      let parts = partitions ~min_val:1 ~remaining:s0 ~slots:d in
      List.iter
        (fun stakes ->
          incr total_partitions;
          let ok_third = max_stake_third stakes s0 in
          let ok_mult = ok_third && multiplicity_bound stakes s0 in
          let ok_distinct = ok_mult && distinct_stakes stakes in
          if ok_third then incr pass_max_third;
          if ok_mult then incr pass_multiplicity;
          if ok_distinct then incr pass_distinct;
          if ok_third then begin
            let orders =
              [
                ("identity", (fun a b -> a < b));
                ("reverse",  (fun a b -> a > b));
              ]
            in
            List.iter
              (fun (name, order_lt) ->
                incr total_runs;
                run_trajectory ~order_lt ~order_name:name stakes ~max_n
                  ~viol_a:viol_a_third ~viol_b:viol_b_third;
                count_trajectory ~order_lt stakes
                  ~total_ticks:total_ticks_third
                  ~high_ticks:high_ticks_third
                  ~thresh_sweep:false;
                if ok_mult then begin
                  run_trajectory ~order_lt ~order_name:name stakes ~max_n
                    ~viol_a:viol_a_mult ~viol_b:viol_b_mult;
                  count_trajectory ~order_lt stakes
                    ~total_ticks:total_ticks_mult
                    ~high_ticks:high_ticks_mult
                    ~thresh_sweep:false
                end;
                if ok_distinct then begin
                  run_trajectory ~order_lt ~order_name:name stakes ~max_n
                    ~viol_a:viol_a_distinct ~viol_b:viol_b_distinct;
                  count_trajectory ~order_lt stakes
                    ~total_ticks:total_ticks_distinct
                    ~high_ticks:high_ticks_distinct
                    ~thresh_sweep:true
                end)
              orders
          end)
        parts
    done
  done;
  Printf.printf "sigma_csq sub-level-set per-tick screen (F-04 + B-target)\n";
  Printf.printf "S0 in [%d, %d], D in [%d, %d], max_n = %d\n"
    s0_min s0_max d_min d_max max_n;
  Printf.printf "Partitions enumerated: %d\n" !total_partitions;
  Printf.printf "  pass max_stake_third  : %d\n" !pass_max_third;
  Printf.printf "  pass multiplicity_bound: %d\n" !pass_multiplicity;
  Printf.printf "  pass distinct_stakes  : %d\n" !pass_distinct;
  Printf.printf "Trajectories run: %d\n" !total_runs;
  Printf.printf "\nTick-coverage per precondition:\n";
  Printf.printf "  %-22s  %12s  %15s\n" "filter" "total ticks" "high-regime ticks";
  Printf.printf "  %-22s  %12d  %15d\n" "max_stake_third"
    !total_ticks_third !high_ticks_third;
  Printf.printf "  %-22s  %12d  %15d\n" "multiplicity_bound"
    !total_ticks_mult !high_ticks_mult;
  Printf.printf "  %-22s  %12d  %15d\n" "distinct_stakes"
    !total_ticks_distinct !high_ticks_distinct;
  let report tag (a_viols : viol list ref) (b_viols : viol list ref)
      ~high_denom =
    Printf.printf
      "\n=== [%s] (high-regime ticks: %d) ===============================\n" tag
      high_denom;
    let na = List.length !a_viols in
    let nb = List.length !b_viols in
    Printf.printf "  (A) F-04 Hypothesis (Delta(Sigma_c^2) > 0 in high regime): %d\n" na;
    Printf.printf "  (B) Closure-target  (B > 0 in high regime)                : %d\n" nb;
    let show kind violations =
      let n = List.length violations in
      if n = 0 then ()
      else begin
        Printf.printf "    First %d %s:\n" (min 10 n) (pp_viol_kind kind);
        let rec go k = function
          | [] -> ()
          | _ when k = 0 -> ()
          | v :: rest ->
              Printf.printf
                "      S0=%d stakes=%s order=%s n=%d Sigma_c2=%d (>=%d?) B=%d Sigma_c2_post=%d Delta=%d\n"
                v.s0
                (stakes_to_string v.stakes)
                v.order v.n v.sigma_c2 (v.s0 * v.s0 / 2) v.b
                v.sigma_c2_post
                (v.sigma_c2_post - v.sigma_c2);
              go (k - 1) rest
        in
        go 10 (List.rev violations)
      end
    in
    show A_Hypothesis !a_viols;
    show B_Closure_target !b_viols
  in
  report "max_stake_third"     viol_a_third    viol_b_third
    ~high_denom:!high_ticks_third;
  report "multiplicity_bound"  viol_a_mult     viol_b_mult
    ~high_denom:!high_ticks_mult;
  report "distinct_stakes"     viol_a_distinct viol_b_distinct
    ~high_denom:!high_ticks_distinct;
  (* === Threshold sweep at strongest precondition (distinct_stakes) ===== *)
  Printf.printf
    "\n=== Threshold sweep (distinct_stakes filter only) =====================\n";
  Printf.printf "  max Sigma_c^2 observed (any S0): %d (Sigma_c^2/S0^2 = %.3f)\n"
    !max_sigma_c2_seen !max_sigma_c2_over_s02;
  Printf.printf "  %-38s  %12s  %12s  %12s\n" "threshold K"
    "high ticks" "(A) viol" "(B) viol";
  for i = 0 to Array.length thresh_labels - 1 do
    Printf.printf "  %-38s  %12d  %12d  %12d\n" thresh_labels.(i)
      thresh_high.(i) thresh_a_viol.(i) thresh_b_viol.(i)
  done
