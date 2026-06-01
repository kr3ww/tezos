(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** SWRR cap-scaling SCREEN — large-D asymptotics of the max-deficit ceiling.

    Component:  Protocol (SWRR) / formal spec — exploratory triage (cont. 93)
    Invocation:
      dune exec src/proto_alpha/lib_protocol/test/formal/swrr/test/\
swrr_cap_scaling_screen.exe

    NOT a conformance test and NOT validation (CONFORMANCE_POLICY.md
    §"Exploratory screens must run the proto code being formalized").  It runs
    the CERTIFIED extraction [SwrrModel.tick] (= the abstract-order max-deficit
    rule; the extracted Rocq spec), NEVER a hand reimplementation — see
    [[feedback-screens-must-run-proto]].  Its single question (a
    verify-before-proving gate, [[feedback-verify-property-before-proving]] /
    [[feedback-test-hypothesis-sufficiency-first]]):

      Under the [max_stake_third] cap (3·s_d ≤ S0), does the worst-case
      max-deficit (= sup_n max_d c_d(n) / S0) PLATEAU below 2 as D → large,
      or does it GROW past 2 (which would refute the c < 2·S0 credit bound,
      and at the 2·S0 gate would refute [at_most_one_near2S0] = the F-02
      fallback Hypothesis)?

    cont. 92 corrected the realized proto ceiling 1.23 → 1.46 and observed it
    RISES with D (reconciling with the uncapped Adler/SPAA-2003 harmonic H(D)),
    explicitly leaving open whether the cap keeps it < 2 for ALL D.  The proto
    probe is bounded by 34 bootstrap delegates / S0 ≤ 400; this screen uses the
    tie-break-ROBUST certified extraction (Adler: the H(D) bound uses no
    tie-break info) to push D into the thousands cheaply.

    Method (faithful):
      - build a clean-genesis state (all credits 0) from an integer stake vector
        satisfying the cap (3·max ≤ S0);
      - run S0 = total_stake [SwrrModel.tick]s (one full SWRR period, by
        [orbit_periodic_at_total_stake]); at every post-tick state record
        max_d c_d (the deficit), the top-two augmented priorities c+s
        (A^{(1)} ≥ A^{(2)}), and the counts #{c+s ≥ S0}, #{c+s ≥ 2·S0}. *)

module SM = SwrrModel

type stats = {
  mutable sup_deficit : float;       (* sup_n max_d c_d / S0 *)
  mutable sup_a1 : float;            (* sup_n top augmented c+s / S0 *)
  mutable sup_a2 : float;            (* sup_n 2nd augmented c+s / S0 *)
  mutable max_above_s0 : int;        (* max_n #{c+s ≥ S0} *)
  mutable max_above_2s0 : int;       (* max_n #{c+s ≥ 2·S0} = F-02 gate *)
}

let fresh () =
  {
    sup_deficit = neg_infinity;
    sup_a1 = neg_infinity;
    sup_a2 = neg_infinity;
    max_above_s0 = 0;
    max_above_2s0 = 0;
  }

(* fold the per-tick statistics of one post-tick state [st] (S0 = [s0]). *)
let record stats ~s0 ~s0f (st : SM.state) =
  let two_s0 = Z.mul (Z.of_int 2) s0 in
  let maxc = ref Z.zero in
  let a1 = ref neg_infinity and a2 = ref neg_infinity in
  let above_s0 = ref 0 and above_2s0 = ref 0 in
  List.iter
    (fun (ds : SM.delegate_state) ->
      let c = ds.d_credit in
      if Z.gt c !maxc then maxc := c ;
      let prio = Z.add c ds.d_stake in
      let pr = Z.to_float prio /. s0f in
      if pr > !a1 then (
        a2 := !a1 ;
        a1 := pr)
      else if pr > !a2 then a2 := pr ;
      if Z.geq prio s0 then incr above_s0 ;
      if Z.geq prio two_s0 then incr above_2s0)
    st ;
  let def = Z.to_float !maxc /. s0f in
  if def > stats.sup_deficit then stats.sup_deficit <- def ;
  if !a1 > stats.sup_a1 then stats.sup_a1 <- !a1 ;
  if !a2 > stats.sup_a2 then stats.sup_a2 <- !a2 ;
  if !above_s0 > stats.max_above_s0 then stats.max_above_s0 <- !above_s0 ;
  if !above_2s0 > stats.max_above_2s0 then stats.max_above_2s0 <- !above_2s0

(* run one full S0-orbit of [SwrrModel.tick] from clean genesis on [stakes]. *)
let run_orbit ?(order = SM.default_int_order) (stakes : int list) : stats =
  let s0_int = List.fold_left ( + ) 0 stakes in
  let s0 = Z.of_int s0_int in
  let s0f = float_of_int s0_int in
  let st0 =
    List.mapi
      (fun i s -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero)
      stakes
  in
  let cfg = SM.make_config ~order ~r:s0 () in
  let stats = fresh () in
  let st = ref st0 in
  (* genesis (all credits 0) then S0 ticks *)
  record stats ~s0 ~s0f st0 ;
  for _ = 1 to s0_int do
    (match SM.tick cfg !st with None -> () | Some (_w, st') -> st := st') ;
    record stats ~s0 ~s0f !st
  done ;
  stats

let cap_ok stakes =
  let s0 = List.fold_left ( + ) 0 stakes in
  let mx = List.fold_left max 0 stakes in
  s0 > 0 && 3 * mx <= s0

(* ---- construction families (all cap-satisfying) ---- *)

(* k bigs of value g, then t tinies of value 1 *)
let bigs_tinies k g t =
  Stdlib.List.init k (fun _ -> g) @ Stdlib.List.init t (fun _ -> 1)

(* geometric ladder: round(base * rho^i), i=0..len-1, floored at 1, then ensure
   cap by prepending tinies if the top entry is > S0/3 *)
let geometric ~top ~rho ~len =
  let rec build i acc =
    if i >= len then List.rev acc
    else
      let v = int_of_float (Float.round (float_of_int top *. (rho ** float_of_int i))) in
      build (i + 1) (max 1 v :: acc)
  in
  build 0 []

(* capped-harmonic: s_i = max(1, round(C / (i+1))) for i=0..len-1.  C tuned so
   the top entry = floor(targetS0/3)-ish; we just pass C and pad with tinies. *)
let harmonic ~c ~len =
  Stdlib.List.init len (fun i ->
      max 1 (int_of_float (Float.round (float_of_int c /. float_of_int (i + 1)))))

let report label stakes =
  if not (cap_ok stakes) then
    Printf.printf "  [SKIP cap-violating] %s\n" label
  else
    let d = List.length stakes in
    let s0 = List.fold_left ( + ) 0 stakes in
    let st = run_orbit stakes in
    Printf.printf
      "  %-26s D=%-5d S0=%-6d  sup_def=%.4f  A1=%.4f  A2=%.4f  #>=S0=%d  \
       #>=2S0=%d\n"
      label d s0 st.sup_deficit st.sup_a1 st.sup_a2 st.max_above_s0
      st.max_above_2s0

let () =
  Printf.printf
    "\n\
     ==== SWRR CAP-SCALING SCREEN (certified SwrrModel.tick, abstract order) \
     ====\n\
    \  Question: does sup max-deficit cross 2 as D grows, under 3*s<=S0?\n\
    \  (#>=2S0 >= 2 would refute at_most_one_near2S0; sup_def >= 2 refutes c<2S0)\n" ;

  Printf.printf "\n  -- (A) VALIDATION vs cont. 92 proto probe (expect ~1.46 ceiling) --\n" ;
  report "cont92 ceiling witness" [1; 1; 1; 1; 62; 62; 62; 62] ;
  report "adv big 3 100 30 (D=33)" (bigs_tinies 3 100 30) ;
  report "adv big 3 60 30 (D=33)" (bigs_tinies 3 60 30) ;
  report "adv big 3 100 12 (D=15)" (bigs_tinies 3 100 12) ;
  report "adv big 3 80 20 (D=23)" (bigs_tinies 3 80 20) ;

  Printf.printf "\n  -- (B) k=3 bigs, FIX g, INCREASE tinies t (does adding tinies push it up?) --\n" ;
  List.iter
    (fun g ->
      List.iter
        (fun t -> report (Printf.sprintf "3x%d + %d tinies" g t) (bigs_tinies 3 g t))
        [10; 30; 60; 120; 250; 500; 1000; 2000])
    [40; 100; 300] ;

  Printf.printf "\n  -- (C) more bigs k, near-cap, scaling D --\n" ;
  List.iter
    (fun (k, g, t) -> report (Printf.sprintf "%dx%d + %d tinies" k g t) (bigs_tinies k g t))
    [
      (4, 60, 60); (6, 60, 200); (10, 60, 600); (20, 60, 1500);
      (4, 200, 100); (8, 200, 600); (16, 200, 2000);
    ] ;

  Printf.printf "\n  -- (D) geometric ladders (capped by leading tinies) --\n" ;
  List.iter
    (fun (rho, len, top) ->
      let lad = geometric ~top ~rho ~len in
      (* pad with tinies so the cap 3*top <= S0 holds *)
      let s0 = List.fold_left ( + ) 0 lad in
      let mx = List.fold_left max 0 lad in
      let pad = max 0 ((3 * mx) - s0) in
      report
        (Printf.sprintf "geo rho=%.2f len=%d top=%d" rho len top)
        (lad @ Stdlib.List.init pad (fun _ -> 1)))
    [
      (0.9, 30, 100); (0.9, 80, 300); (0.95, 150, 600);
      (0.8, 50, 200); (0.7, 40, 300);
    ] ;

  Printf.printf "\n  -- (E) capped-harmonic ladders (Adler worst-case shape, capped) --\n" ;
  List.iter
    (fun (c, len) ->
      let h = harmonic ~c ~len in
      let s0 = List.fold_left ( + ) 0 h in
      let mx = List.fold_left max 0 h in
      let pad = max 0 ((3 * mx) - s0) in
      report
        (Printf.sprintf "harm C=%d len=%d" c len)
        (h @ Stdlib.List.init pad (fun _ -> 1)))
    [(100, 50); (300, 100); (600, 200); (1000, 400); (2000, 800)] ;

  (* (F) FOCUSED ridge search: the worst family is "k near-cap bigs + tuned
     tinies".  Parametrise by the TARGET big-weight w = g/(k*g+t) ⟹ t =
     round(g*(1/w - k)); sweep w toward the cap 1/3 and report the running max.
     [[feedback-sweep-range-adversarial]]: hunt the true ridge, don't just
     cover it. *)
  Printf.printf "\n  -- (F) FOCUSED ridge search (k near-cap bigs + tuned tinies) --\n" ;
  let best_def = ref (0., "") and best_a2 = ref (0., "") and best_a1 = ref (0., "") in
  List.iter
    (fun k ->
      List.iter
        (fun g ->
          List.iter
            (fun w ->
              let t = int_of_float (Float.round (float_of_int g *. ((1.0 /. w) -. float_of_int k))) in
              if t >= 0 then (
                let stakes = bigs_tinies k g t in
                if cap_ok stakes then (
                  let st = run_orbit stakes in
                  let tag = Printf.sprintf "k=%d g=%d t=%d (w=%.3f D=%d S0=%d)" k g t w (k + t) (k * g + t) in
                  if st.sup_deficit > fst !best_def then best_def := (st.sup_deficit, tag) ;
                  if st.sup_a2 > fst !best_a2 then best_a2 := (st.sup_a2, tag) ;
                  if st.sup_a1 > fst !best_a1 then best_a1 := (st.sup_a1, tag) ;
                  if st.sup_a2 >= 2.0 then
                    Printf.printf "  *** GATE BREAK (A2>=2): %s  A2=%.4f ***\n" tag st.sup_a2 ;
                  if st.sup_deficit >= 2.0 then
                    Printf.printf "  *** BOUND BREAK (sup_def>=2): %s  sup_def=%.4f ***\n" tag st.sup_deficit)))
            [0.18; 0.20; 0.22; 0.24; 0.26; 0.27; 0.28; 0.29; 0.30; 0.31; 0.32; 0.328; 0.333])
        [60; 150; 300; 600; 1200])
    [2; 3; 4; 5; 6; 8] ;
  Printf.printf "  ridge max sup_def = %.4f  at  %s\n" (fst !best_def) (snd !best_def) ;
  Printf.printf "  ridge max A2(gate)= %.4f  at  %s\n" (fst !best_a2) (snd !best_a2) ;
  Printf.printf "  ridge max A1      = %.4f  at  %s\n" (fst !best_a1) (snd !best_a1) ;

  (* (G) plateau vs growth at VERY large scale on the worst ridge shapes.  If
     sup_def / A2 keep climbing toward 2 here, the abstract-order bound is
     tight/at risk; if they saturate, the cap holds it < 2. *)
  Printf.printf "\n  -- (G) scale check: k=4 w=0.24 ridge (gave 1.68) at growing scale --\n" ;
  List.iter
    (fun g ->
      let t = int_of_float (Float.round (float_of_int g *. ((1.0 /. 0.24) -. 4.0))) in
      report (Printf.sprintf "4x%d + %d tinies" g t) (bigs_tinies 4 g t))
    [600; 1500; 3000; 6000; 12000] ;
  (* (H) does the abstract-order ridge CLIMB toward 2 as k grows?  k EQUAL bigs
     at weight w = frac/k (just under feasibility k*w<1), small tiny sliver.
     If sup_def/A2 -> 2 with k, the abstract bound is TIGHT (cap doesn't help
     the abstract order; the 2*S0 is the worst-static-tie-break artifact). *)
  Printf.printf "\n  -- (H) k-climb: k EQUAL bigs (w=0.92/k) + tiny sliver, fixed scale --\n" ;
  List.iter
    (fun k ->
      let g = 1000 in
      (* w = g/(k*g+t) = 0.92/k  =>  t = g*(k/0.92 - k) = g*k*(1/0.92 - 1) *)
      let t = int_of_float (Float.round (float_of_int (g * k) *. ((1.0 /. 0.92) -. 1.0))) in
      report (Printf.sprintf "%d bigs x%d + %d tinies" k g t) (bigs_tinies k g t))
    [3; 4; 6; 8; 12; 16; 24; 40; 60] ;

  (* (I) does the high ceiling REQUIRE exact-tie clusters?  Perturb the k bigs
     to DISTINCT values g, g+1, ..., g+k-1 (mainnet mult=1 regime); tinies stay
     unit.  If sup_def collapses toward ~1.46, the abstract ceiling is a
     tied-cluster + pessimal-static-order artifact and the distinct-stake
     (realistic) ceiling is much lower. *)
  (* (J) push k VERY large (small bigs g=30 for speed; same weight shape) to
     confirm the asymptote is AT 2 and does NOT cross it (a crossing would
     refute credit_upper_bound for the abstract order). *)
  Printf.printf "\n  -- (J) large-k asymptote: does sup_def cross 2?  (g=30, w~0.92/k) --\n" ;
  List.iter
    (fun k ->
      let g = 30 in
      let t = int_of_float (Float.round (float_of_int (g * k) *. ((1.0 /. 0.92) -. 1.0))) in
      report (Printf.sprintf "%d bigs x%d + %d tinies" k g t) (bigs_tinies k g t))
    [60; 100; 150; 250; 400; 600] ;

  Printf.printf "\n  -- (I) DISTINCT bigs (g..g+k-1) + unit tinies: tie-cluster vs distinct --\n" ;
  List.iter
    (fun (k, g, t) ->
      let bigs = Stdlib.List.init k (fun i -> g + i) in
      let stakes = bigs @ Stdlib.List.init t (fun _ -> 1) in
      report (Printf.sprintf "DISTINCT %d bigs ~%d + %d tinies" k g t) stakes)
    [(4, 600, 100); (5, 1200, 667); (6, 1000, 480); (8, 1000, 800); (12, 1000, 2000)] ;

  Printf.printf
    "\n\
    \  READ: if sup_def stays < 2 and #>=2S0 = 0 across all rows (esp. large D),\n\
    \  that is strong evidence the cap keeps the ceiling < 2 for all D (supports\n\
    \  direction (1)).  Any row with sup_def >= 2 or #>=2S0 >= 2 would be a\n\
    \  refutation witness — capture and stop.\n%!"
