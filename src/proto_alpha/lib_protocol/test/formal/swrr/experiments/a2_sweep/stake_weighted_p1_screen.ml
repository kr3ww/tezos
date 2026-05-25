(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** REFUTATION ARTIFACT — stake_weighted_P1 empirical screen.

    Documents the 2026-05-23 falsification of the candidate Hypothesis

        S0 · W(n)  >=  n · Sigma s_d ^ 2

    (where W(n) = sum_{t=1..n} d_stake(winner_t)) that was briefly
    introduced into [theories/PhiABound.v] as the directional form of a
    "stake-weighted P1" claim, and subsequently retracted.

    Result (this driver):

      precondition         partitions passing   violations / 333280 ticks
      max_stake_third      2083                 172707   (~52%)
      multiplicity_bound   475                  37307    (~22%)
      distinct_stakes      137                  10783    (~9.7%)

    Minimal counterexample at the strongest precondition surface:

      S0 = 15, stakes = [1; 2; 3; 4; 5], n = 4, identity tiebreak
      W(4) = 14, so S0*W = 210 < 220 = n*Sigma_s2.

    Structural reading.  B(n) := n*Sigma_s2 - S0*W(n) is NOT
    sign-controlled.  It oscillates around 0, bounded in magnitude by
    sqrt(2)*S0^2 via Cauchy-Schwarz on the existing empirical
    Sigma_c2 <= 2*S0^2 bound.  Any directional Lyapunov-style
    cumulative-form Hypothesis on B is structurally wrong; only a
    magnitude bound holds.

    The screener is retained as evidence record; see the
    Direction A retraction entry in
    [memory/project_swrr_phia_session.md] and the file header comment
    in [theories/PhiABound.v] for the apparatus disposition.

    Adversarial axes (kept as the screening template):

      * S0 in [3, 30]
      * D in [2, 6]
      * Stake compositions: ALL multisets summing to S0 (with and
        without duplicate filter)
      * Tie-break orders: identity and reverse
      * Trajectory length n in [1, 80] *)

type ds = { id : int; s : int; mutable c : int }

let total_stake st = List.fold_left (fun acc d -> acc + d.s) 0 st

let sum_sq_stakes st = List.fold_left (fun acc d -> acc + d.s * d.s) 0 st

let credit_increment st =
  List.map (fun d -> { d with c = d.c + d.s }) st

(* order_lt id_a id_b = true means id_a strictly precedes id_b in the
   tie-break order.  pick_winner: argmax credit, tie-break by order. *)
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

let lookup_stake (st : ds list) (i : int) : int =
  match List.find_opt (fun d -> d.id = i) st with
  | Some d -> d.s
  | None -> 0

let init (stakes : int list) : ds list =
  List.mapi (fun i s -> { id = i; s; c = 0 }) stakes

(* Run the trajectory and return list of violation tuples (n, w_total, lhs, rhs). *)
let run_trajectory ~order_lt ~order_name (stakes : int list) ~(max_n : int)
    ~(violations : (string * int list * int * int * int * int) list ref) : unit =
  let st_entry = init stakes in
  let s0 = total_stake st_entry in
  let sum_sq = sum_sq_stakes st_entry in
  let rec loop st n w_total =
    if n > max_n then ()
    else
      match tick ~order_lt st with
      | None -> ()
      | Some (winner, st') ->
          let w_total = w_total + lookup_stake st_entry winner in
          let lhs = s0 * w_total in
          let rhs = n * sum_sq in
          if lhs < rhs then
            violations :=
              (order_name, stakes, n, w_total, lhs, rhs) :: !violations;
          loop st' (n + 1) w_total
  in
  loop st_entry 1 0

(* Enumerate non-decreasing stake multisets of [d] parts summing to [s0],
   each part >= 1. *)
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

(* stake_multiplicity_bound: for each delegate d, 3 * mult(s_d) * s_d <= s0.
   Subsumes max_stake_third when multiplicities are all >= 1 (always
   true on a non-empty state). *)
let multiplicity_bound stakes s0 =
  List.for_all
    (fun s ->
      let mult = List.fold_left (fun a v -> if v = s then a + 1 else a) 0 stakes in
      3 * mult * s <= s0)
    stakes

(* Distinct-stakes precondition: stricter than multiplicity_bound; every
   stake value occurs exactly once (the historical no_duplicate_stakes
   form, now superseded by multiplicity_bound but useful as the
   strictest filter). *)
let distinct_stakes stakes =
  let sorted = List.sort compare stakes in
  let rec check = function
    | [] | [_] -> true
    | a :: (b :: _ as rest) -> a <> b && check rest
  in
  check sorted

let stakes_to_string stakes =
  "[" ^ String.concat ";" (List.map string_of_int stakes) ^ "]"

(* === Main =============================================================== *)

let () =
  let s0_min = 3 in
  let s0_max = 30 in
  let d_min = 2 in
  let d_max = 6 in
  let max_n = 80 in
  (* Screen each precondition surface independently.  Tracked totals
     correspond to the strictest precondition under which the state
     passes; violations are listed per-precondition. *)
  let viol_max_third = ref [] in
  let viol_multiplicity = ref [] in
  let viol_distinct = ref [] in
  let total_partitions = ref 0 in
  let pass_max_third = ref 0 in
  let pass_multiplicity = ref 0 in
  let pass_distinct = ref 0 in
  let total_runs = ref 0 in
  for s0 = s0_min to s0_max do
    for d = d_min to d_max do
      let parts = partitions ~min_val:1 ~remaining:s0 ~slots:d in
      List.iter
        (fun stakes ->
          incr total_partitions;
          let ok_max_third = max_stake_third stakes s0 in
          let ok_mult = ok_max_third && multiplicity_bound stakes s0 in
          let ok_distinct = ok_mult && distinct_stakes stakes in
          if ok_max_third then incr pass_max_third;
          if ok_mult then incr pass_multiplicity;
          if ok_distinct then incr pass_distinct;
          if ok_max_third then begin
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
                  ~violations:viol_max_third;
                if ok_mult then
                  run_trajectory ~order_lt ~order_name:name stakes ~max_n
                    ~violations:viol_multiplicity;
                if ok_distinct then
                  run_trajectory ~order_lt ~order_name:name stakes ~max_n
                    ~violations:viol_distinct)
              orders
          end)
        parts
    done
  done;
  Printf.printf "stake_weighted_P1 empirical screen\n";
  Printf.printf "S0 in [%d, %d], D in [%d, %d], max_n = %d\n"
    s0_min s0_max d_min d_max max_n;
  Printf.printf "Partitions enumerated: %d\n" !total_partitions;
  Printf.printf "  pass max_stake_third  : %d\n" !pass_max_third;
  Printf.printf "  pass multiplicity_bound: %d\n" !pass_multiplicity;
  Printf.printf "  pass distinct_stakes  : %d\n" !pass_distinct;
  Printf.printf "Trajectories run (2 orders per max_third-passing): %d\n"
    !total_runs;
  let report name violations =
    let nv = List.length violations in
    Printf.printf "\n[%s] violations of S0*W(n) >= n*sum_sq: %d\n" name nv;
    if nv > 0 then begin
      Printf.printf "First %d:\n" (min 10 nv);
      let rec show k = function
        | [] -> ()
        | _ when k = 0 -> ()
        | (order_name, stakes, n, w_total, lhs, rhs) :: rest ->
            let s0 = List.fold_left (+) 0 stakes in
            Printf.printf
              "  S0=%d  stakes=%s  order=%s  n=%d  W=%d  S0*W=%d  n*Sigma_s2=%d  gap=%d\n"
              s0 (stakes_to_string stakes) order_name n w_total lhs rhs
              (rhs - lhs);
            show (k - 1) rest
      in
      show 10 (List.rev violations)
    end
  in
  report "max_stake_third"     !viol_max_third;
  report "multiplicity_bound"  !viol_multiplicity;
  report "distinct_stakes"     !viol_distinct
