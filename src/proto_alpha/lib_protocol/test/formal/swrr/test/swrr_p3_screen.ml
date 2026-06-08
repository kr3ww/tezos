(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** SWRR P3 / F-03 SCREEN — verify-before-proving for the temporal-dispersion
    property and the [no_consecutive_repeats] Section Hypothesis.

    Component:  Protocol (SWRR) / formal spec — exploratory triage (F-03)
    Invocation:
      dune exec src/proto_alpha/lib_protocol/test/formal/swrr/test/\
swrr_p3_screen.exe

    NOT a conformance test and NOT validation (CONFORMANCE_POLICY.md
    §"Exploratory screens must run the proto code being formalized").  It runs
    the CERTIFIED extraction [SwrrModel.tick] (the extracted Rocq spec — the
    abstract-order greedy max-deficit rule), NEVER a hand reimplementation —
    see [[feedback-screens-must-run-proto]].

    Question (verify-before-proving gate,
    [[feedback-verify-property-before-proving]]):
      The team reports a delegate CAN win twice in a row, contradicting
      [no_consecutive_repeats] (which claims no consecutive equal winners
      under [max_stake_third], i.e. 3·s_d ≤ S0).  LaTeX P3 (thm:dispersion)
      claims: Selected(L)=Selected(L+1)=i ⟹ s_i ≥ S/3.

      DECISION: scan [selected_of]/[tick] for consecutive equal winners and
      record the repeating delegate's stake fraction f = s_i/S0.
        (a) if every repeat has f ≥ 1/3        → LaTeX P3 TRUE,
            [no_consecutive_repeats] FALSE only at the corner.
        (b) if some repeat has f < 1/3         → LaTeX P3 FALSE (reframe/delete).
      We separately track repeats that occur under the cap 3·s_max ≤ S0
      (the exact hypothesis of [no_consecutive_repeats]) — any such repeat
      directly falsifies the Section Hypothesis. *)

module SM = SwrrModel

(* run [n_ticks] of [SwrrModel.tick] from clean genesis (credit 0); return the
   winner sequence as an int array. *)
let winner_sequence ?(order = SM.default_int_order) (stakes : int list)
    (n_ticks : int) : int array =
  let st0 =
    List.mapi
      (fun i s -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero)
      stakes
  in
  let s0 = List.fold_left ( + ) 0 stakes in
  let cfg = SM.make_config ~order ~r:(Z.of_int s0) () in
  let out = Array.make n_ticks (-1) in
  let st = ref st0 in
  (try
     for n = 0 to n_ticks - 1 do
       match SM.tick cfg !st with
       | None -> raise Exit
       | Some (w, st') ->
           out.(n) <- w ;
           st := st'
     done
   with Exit -> ()) ;
  out

(* a consecutive-repeat event: (stake fraction of repeater, the config, S0,
   capped?, the repeating delegate id, tick index of the second win). *)
type event = {
  frac : float;
  stakes : int list;
  s0 : int;
  capped : bool;
  rep_id : int;
  tick2 : int;
  wrap : bool;  (* true iff the pair straddles a period boundary *)
}

let rec gcd a b = if b = 0 then a else gcd b (a mod b)

let list_gcd = function [] -> 1 | x :: r -> List.fold_left gcd x r

let scan_config ?(order = SM.default_int_order) (stakes : int list)
    (n_ticks : int) : event list =
  let s0 = List.fold_left ( + ) 0 stakes in
  if s0 <= 0 then []
  else begin
    let s_max = List.fold_left max 0 stakes in
    let capped = 3 * s_max <= s0 in
    let period = s0 / list_gcd stakes in
    let stake_arr = Array.of_list stakes in
    let seq = winner_sequence ~order stakes n_ticks in
    let evs = ref [] in
    for n = 1 to Array.length seq - 1 do
      if seq.(n) >= 0 && seq.(n) = seq.(n - 1) then begin
        let id = seq.(n) in
        let frac = float_of_int stake_arr.(id) /. float_of_int s0 in
        let wrap = n mod period = 0 in
        evs := {frac; stakes; s0; capped; rep_id = id; tick2 = n; wrap} :: !evs
      end
    done ;
    !evs
  end

(* ---------------------------------------------------------------------- *)
(* config generators                                                       *)
(* ---------------------------------------------------------------------- *)

(* all distinct-or-not integer stake vectors of length d with entries in
   [1, maxs], up to a cap on the number generated (lexicographic, sorted
   ascending to dedup permutations). *)
let rec partitions_le d maxs =
  if d = 0 then [[]]
  else
    List.concat_map
      (fun first ->
        List.filter_map
          (fun rest ->
            match rest with
            | [] -> Some [first]
            | hd :: _ -> if hd >= first then Some (first :: rest) else None)
          (partitions_le (d - 1) maxs))
      (List.init maxs (fun i -> i + 1))

let all_configs ~d_lo ~d_hi ~maxs =
  List.concat_map (fun d -> partitions_le d maxs) (List.init (d_hi - d_lo + 1) (fun i -> i + d_lo))

(* ---------------------------------------------------------------------- *)
(* main                                                                    *)
(* ---------------------------------------------------------------------- *)

let () =
  Printf.printf
    "===== SWRR P3 / F-03 screen — consecutive-winner regime =====\n\n" ;
  Printf.printf
    "Driving the CERTIFIED extraction SwrrModel.tick (abstract-order greedy).\n\
     A consecutive repeat = Selected(n-1)=Selected(n).  We record the\n\
     repeating delegate's stake fraction f = s_i/S0.\n\n" ;
  (* exhaustive small sweep: D in [2,8], stakes in [1, maxs] *)
  let maxs = 12 in
  let configs = all_configs ~d_lo:2 ~d_hi:8 ~maxs in
  Printf.printf
    "Sweep: D in [2,8], stake entries in [1,%d], %d distinct configs, two\n\
     tie-break orders (ascending id, descending id), 2 full S0-orbits each.\n\n"
    maxs (List.length configs) ;
  let orders =
    [("asc", SM.default_int_order); ("desc", (fun a b -> a > b))]
  in
  let all_events = ref [] in
  List.iter
    (fun (_oname, order) ->
      List.iter
        (fun stakes ->
          let s0 = List.fold_left ( + ) 0 stakes in
          (* exactly ONE orbit: from clean genesis credits return to 0 after
             S0 ticks, so pairs (n-1,n) for n in [1, S0-1] are strictly
             internal — no wrap-around / boundary ambiguity. *)
          let n_ticks = s0 in
          let evs = scan_config ~order stakes n_ticks in
          all_events := evs @ !all_events)
        configs)
    orders ;
  let events = !all_events in
  let n_events = List.length events in
  Printf.printf "Total consecutive-repeat events observed: %d\n" n_events ;
  if n_events = 0 then
    Printf.printf
      "\n>>> NO consecutive repeats found anywhere in the sweep.\n\
       \    no_consecutive_repeats survives this sweep.\n"
  else begin
    (* overall minimum fraction *)
    let min_ev =
      List.fold_left
        (fun acc e -> if e.frac < acc.frac then e else acc)
        (List.hd events) (List.tl events)
    in
    (* minimum fraction among CAPPED configs (the exact hypothesis of
       no_consecutive_repeats) *)
    let capped_events = List.filter (fun e -> e.capped) events in
    Printf.printf "  of which under the cap 3·s_max ≤ S0: %d\n\n"
      (List.length capped_events) ;
    Printf.printf "OVERALL minimum repeater fraction f = s_i/S0:\n" ;
    Printf.printf
      "  f = %.4f   (1/3 = %.4f)   %s\n\
       \    config = %s   S0=%d   repeater id=%d (stake %d)   tick=%d   capped=%b\n\n"
      min_ev.frac (1.0 /. 3.0)
      (if min_ev.frac < 1.0 /. 3.0 then "*** BELOW 1/3 — branch (b): LaTeX P3 FALSE ***"
       else ">= 1/3 — branch (a)")
      (String.concat ";" (List.map string_of_int min_ev.stakes))
      min_ev.s0 min_ev.rep_id
      (List.nth min_ev.stakes min_ev.rep_id)
      min_ev.tick2 min_ev.capped ;
    (match capped_events with
    | [] ->
        Printf.printf
          "Under the cap 3·s_max ≤ S0: NO consecutive repeats.\n\
           \  => no_consecutive_repeats SURVIVES on this sweep (cap is load-bearing).\n"
    | _ ->
        let cmin =
          List.fold_left
            (fun acc e -> if e.frac < acc.frac then e else acc)
            (List.hd capped_events) (List.tl capped_events)
        in
        Printf.printf
          "Under the cap 3·s_max ≤ S0 (hypothesis of no_consecutive_repeats):\n\
           \  REPEAT FOUND => no_consecutive_repeats is FALSE.\n\
           \  min capped repeater fraction f = %.4f\n\
           \    config = %s   S0=%d   repeater id=%d (stake %d)   tick=%d\n"
          cmin.frac
          (String.concat ";" (List.map string_of_int cmin.stakes))
          cmin.s0 cmin.rep_id
          (List.nth cmin.stakes cmin.rep_id)
          cmin.tick2) ;
    (* histogram of fractions in buckets to see the regime shape *)
    (* Break out INTERIOR (mid-period, no wrap) repeats — the unimpeachable
       witnesses — from WRAP (period-boundary) repeats. *)
    let interior = List.filter (fun e -> not e.wrap) events in
    let wrap = List.filter (fun e -> e.wrap) events in
    Printf.printf "\nSplit by position: %d INTERIOR (mid-period), %d WRAP (period boundary)\n"
      (List.length interior) (List.length wrap) ;
    let report_min label evs =
      match evs with
      | [] -> Printf.printf "  %s: none\n" label
      | hd :: tl ->
          let m = List.fold_left (fun a e -> if e.frac < a.frac then e else a) hd tl in
          Printf.printf
            "  %s: min f=%.4f  [%s] S0=%d rep=id%d stake=%d tick=%d capped=%b\n"
            label m.frac
            (String.concat ";" (List.map string_of_int m.stakes))
            m.s0 m.rep_id (List.nth m.stakes m.rep_id) m.tick2 m.capped
    in
    report_min "INTERIOR min frac (all)" interior ;
    report_min "INTERIOR min frac (capped)" (List.filter (fun e -> e.capped) interior) ;
    report_min "WRAP min frac (capped)" (List.filter (fun e -> e.capped) wrap) ;
    (* smallest hand-verifiable INTERIOR witnesses strictly below 1/3 *)
    let below = List.filter (fun e -> e.frac < 1.0 /. 3.0 && e.capped) interior in
    let below_sorted =
      List.sort
        (fun a b -> if a.s0 <> b.s0 then compare a.s0 b.s0 else compare a.frac b.frac)
        below
    in
    let rec take n = function [] -> [] | x :: r -> if n = 0 then [] else x :: take (n - 1) r in
    Printf.printf
      "\nSmallest INTERIOR (mid-period) hand-verifiable witnesses with f < 1/3 (capped):\n" ;
    List.iter
      (fun e ->
        Printf.printf
          "  S0=%-4d D=%-2d stakes=[%s]  repeater id=%d stake=%d  f=%.4f  tick=%d\n"
          e.s0 (List.length e.stakes)
          (String.concat ";" (List.map string_of_int e.stakes))
          e.rep_id (List.nth e.stakes e.rep_id) e.frac e.tick2)
      (take 8 below_sorted) ;
    (* VERIFY-BEFORE-PROVING the candidate replacement theorem:
       genuine P3 := consecutive ⟹ 2·D·s_i > S0  (i.e. s_i > S0/(2D)).
       Count violations across the whole sweep; ALSO track the tightest
       margin min over events of (2·D·s_i − S0) to see how slack the bound is. *)
    let viol = ref 0 in
    let tight = ref max_float in
    let tight_ev = ref None in
    List.iter
      (fun e ->
        let d = List.length e.stakes in
        let si = List.nth e.stakes e.rep_id in
        let lhs = 2 * d * si in
        if lhs <= e.s0 then incr viol ;
        let margin = float_of_int (lhs - e.s0) /. float_of_int e.s0 in
        if margin < !tight then (
          tight := margin ;
          tight_ev := Some e))
      events ;
    Printf.printf
      "\nCandidate replacement theorem  P3' : consecutive ⟹ 2·D·s_i > S0:\n\
       \  violations across %d events: %d  %s\n"
      n_events !viol
      (if !viol = 0 then "*** HOLDS on the entire sweep ***"
       else "*** REFUTED — pick a weaker bound ***") ;
    (match !tight_ev with
    | Some e ->
        Printf.printf
          "  tightest margin (2·D·s_i−S0)/S0 = %.4f  [%s] D=%d s_i=%d S0=%d\n"
          !tight
          (String.concat ";" (List.map string_of_int e.stakes))
          (List.length e.stakes)
          (List.nth e.stakes e.rep_id)
          e.s0
    | None -> ()) ;
    Printf.printf "\nFraction distribution of repeaters (all events):\n" ;
    let buckets = [|0.0; 0.1; 0.2; 1.0 /. 3.0; 0.4; 0.5; 0.667; 1.0|] in
    for b = 0 to Array.length buckets - 2 do
      let lo = buckets.(b) and hi = buckets.(b + 1) in
      let cnt =
        List.length
          (List.filter (fun e -> e.frac >= lo && e.frac < hi) events)
      in
      Printf.printf "  [%.3f, %.3f) : %d\n" lo hi cnt
    done
  end
