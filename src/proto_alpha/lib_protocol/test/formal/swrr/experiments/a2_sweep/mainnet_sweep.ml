(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** Empirical at_most_one_A2 sweep on the actual Mainnet baking-power
    distribution.

    Loads [/tmp/mainnet_baking_powers.json] (pre-fetched from
    https://api.tzkt.io/v1/delegates?active=true&select=bakingPower) and
    runs SWRR dynamics from clean genesis for [max_ticks] ticks under the
    proto-style tick (faithful reimpl of swrr_sampler.ml).

    Reports:
    - max |c_d| observed over all ticks (tests credit_bound = |c| < S0)
    - first step (if any) with > 1 A2 delegate (tests
      at_most_one_A2_preservation)
    - first bracket violation (if any) *)

open SwrrModel

let max_ticks = 10800 (* one full mainnet cycle *)

(* Proto-style tick — same as in a2_sweep.ml *)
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

(* Parse the bakingPower JSON array.  Pre-fetched via:
     curl https://api.tzkt.io/v1/delegates?active=true&select=bakingPower\
       \&limit=10000&sort.desc=bakingPower > /tmp/mainnet_baking_powers.json *)
let parse_baking_powers path =
  let ic = open_in path in
  let len = in_channel_length ic in
  let buf = Bytes.create len in
  really_input ic buf 0 len;
  close_in ic;
  let s = Bytes.to_string buf in
  let s = String.sub s 1 (String.length s - 2) in (* strip [...] *)
  let parts = String.split_on_char ',' s in
  List.filter_map
    (fun p ->
      let p = String.trim p in
      if p = "" then None else Some (Z.of_string p))
    parts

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

let abs_z z = if Z.sign z < 0 then Z.neg z else z

let max_abs_credit st =
  List.fold_left (fun acc d -> Z.max acc (abs_z d.d_credit)) Z.zero st

(* Sum of the two largest credits = max over distinct pairs (d,e) of
   [d_credit d + d_credit e].  Tests credit_sum_bound: c_d + c_e <= S0
   for ALL pairs holds iff this top-two sum <= S0. *)
let top_two_sum st =
  let credits = List.map (fun d -> d.d_credit) st in
  let sorted = List.sort (fun a b -> Z.compare b a) credits in
  match sorted with a :: b :: _ -> Z.add a b | [a] -> a | [] -> Z.zero

(* The two delegates with the largest credit (for characterising violations). *)
let top_two_delegates st =
  match List.sort (fun a b -> Z.compare b.d_credit a.d_credit) st with
  | d1 :: d2 :: _ -> Some (d1, d2)
  | _ -> None

(* How many delegates currently have strictly positive credit. *)
let count_positive st =
  List.fold_left (fun acc d -> if Z.sign d.d_credit > 0 then acc + 1 else acc) 0 st

let () =
  Printf.printf "==== Mainnet SWRR at_most_one_A2 sweep ====\n";
  let baking_powers = parse_baking_powers "/tmp/mainnet_baking_powers.json" in
  let baking_powers = List.filter (fun bp -> Z.sign bp > 0) baking_powers in
  let d = List.length baking_powers in
  let s0 = List.fold_left Z.add Z.zero baking_powers in
  Printf.printf "Active delegates (nonzero bakingPower): %d\n" d;
  Printf.printf "Total S0 (sum of bakingPower): %s\n" (Z.to_string s0);
  Printf.printf "Max bakingPower: %s\n"
    (Z.to_string (List.fold_left Z.max Z.zero baking_powers));
  Printf.printf "Min bakingPower: %s\n"
    (Z.to_string
       (List.fold_left
          (fun acc x -> if Z.sign acc = 0 || Z.lt x acc then x else acc)
          Z.zero baking_powers));
  Printf.printf "Running %d ticks under proto-style…\n%!" max_ticks;
  let st0 =
    List.mapi
      (fun i s -> mk_delegate_state ~id:i ~stake:s ~credit:Z.zero)
      baking_powers
  in
  (* Proto's init_credit_list = reverse of stakes_pk; we model stakes_pk =
     ascending id, so initial list = descending id. *)
  let st0 = List.rev st0 in
  let global_max_abs = ref Z.zero in
  let global_max_a2 = ref 0 in
  let first_a2_violation = ref None in
  let first_bracket_violation = ref None in
  let global_max_pair_sum = ref (Z.neg s0) in
  let first_sum_violation = ref None in
  let violation_count = ref 0 in
  let n_gt_110 = ref 0 in
  let n_gt_120 = ref 0 in
  let worst = ref None in
  let rec loop n st =
    if n > max_ticks then ()
    else begin
      let m = max_abs_credit st in
      if Z.gt m !global_max_abs then global_max_abs := m;
      let psum = top_two_sum st in
      if Z.gt psum s0 then incr violation_count;
      if Z.gt (Z.mul (Z.of_int 10) psum) (Z.mul (Z.of_int 11) s0) then
        incr n_gt_110;
      if Z.gt (Z.mul (Z.of_int 10) psum) (Z.mul (Z.of_int 12) s0) then
        incr n_gt_120;
      if Z.gt psum !global_max_pair_sum then begin
        global_max_pair_sum := psum;
        worst := Some (n, top_two_delegates st, count_positive st)
      end;
      if Z.gt psum s0 && !first_sum_violation = None then
        first_sum_violation := Some (n, psum);
      let a2 = count_a2 n st s0 in
      if a2 > !global_max_a2 then global_max_a2 := a2;
      if a2 > 1 && !first_a2_violation = None then
        first_a2_violation := Some (n, a2);
      if not (bracket_holds n st s0) && !first_bracket_violation = None then
        first_bracket_violation := Some n;
      if n mod 1000 = 0 then
        Printf.printf "  tick %d: |A2|=%d max|c|=%s top2sum=%s\n%!"
          n a2 (Z.to_string m) (Z.to_string psum);
      match proto_tick st s0 with
      | None -> ()
      | Some (_, st') -> loop (n + 1) st'
    end
  in
  loop 0 st0;
  Printf.printf "\n==== Results ====\n";
  Printf.printf "Max |c| observed across all ticks: %s\n"
    (Z.to_string !global_max_abs);
  Printf.printf "Max A2 count observed: %d\n" !global_max_a2;
  Printf.printf "S0 (for comparison): %s\n" (Z.to_string s0);
  Printf.printf "max|c| < S0 (credit_bound strict)? %b\n"
    (Z.lt !global_max_abs s0);
  Printf.printf "Max (top-two credit sum) observed: %s\n"
    (Z.to_string !global_max_pair_sum);
  Printf.printf "credit_sum_bound (c_d + c_e <= S0 for ALL pairs) holds? %b\n"
    (Z.leq !global_max_pair_sum s0);
  Printf.printf "  (ratio max-pair-sum / S0 = %.4f)\n"
    (Z.to_float !global_max_pair_sum /. Z.to_float s0);
  Printf.printf "First step with a pair sum > S0: %s\n"
    (match !first_sum_violation with
     | None -> "(none)"
     | Some (n, ps) -> Printf.sprintf "n=%d, pair_sum=%s" n (Z.to_string ps));
  Printf.printf "Total violating ticks (pair_sum > S0): %d / %d (%.1f%%)\n"
    !violation_count (max_ticks + 1)
    (100. *. float_of_int !violation_count /. float_of_int (max_ticks + 1));
  Printf.printf "  ticks with ratio > 1.1: %d ; > 1.2: %d\n" !n_gt_110 !n_gt_120;
  (match !worst with
   | Some (n, Some (d1, d2), npos) ->
       Printf.printf
         "Worst tick n=%d (%d delegates with positive credit):\n\
         \  top1: id=%d  stake/S0=%.4f  credit/S0=%.4f\n\
         \  top2: id=%d  stake/S0=%.4f  credit/S0=%.4f\n\
         \  (id 0 = largest stake, id %d = smallest)\n"
         n npos
         d1.d_id
         (Z.to_float d1.d_stake /. Z.to_float s0)
         (Z.to_float d1.d_credit /. Z.to_float s0)
         d2.d_id
         (Z.to_float d2.d_stake /. Z.to_float s0)
         (Z.to_float d2.d_credit /. Z.to_float s0)
         (d - 1)
   | _ -> ());
  Printf.printf "First step with |A2| > 1: %s\n"
    (match !first_a2_violation with
     | None -> "(none)"
     | Some (n, a2) -> Printf.sprintf "n=%d, |A2|=%d" n a2);
  Printf.printf "First bracket violation: %s\n"
    (match !first_bracket_violation with
     | None -> "(none)"
     | Some n -> Printf.sprintf "n=%d" n)
