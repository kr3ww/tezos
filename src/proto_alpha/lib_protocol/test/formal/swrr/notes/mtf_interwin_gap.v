(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* mtf_interwin_gap.v — cont. 95 verify-before-proving screen for the
   SINGLE-DELEGATE inter-win-gap angle (the residual locus pinned by cont. 94:
   bound one delegate's deficit via orbit periodicity).

   THEORY.  c_i(n) = n*s_i - k_i(n)*S0 (nemkovych); over an S0-orbit each i wins
   EXACTLY s_i times (orbit_periodic).  The deficit peak is bounded by the
   longest non-win run = the max inter-win gap g_i:
        max_n c_i(n) <= g_i * s_i      (peak just before a win)
   so the single-delegate bound  c_i < 2*S0  <=>  g_i < 2*S0/s_i,
   i.e. NO delegate ever waits more than 2x its mean gap (S0/s_i) between wins.

   This screen runs the REAL [SwrrMtf.tick_mtf] (screen-fidelity), clean
   genesis, full S0-orbit, records the winner-id SEQUENCE, and computes per
   delegate the max CYCLIC inter-win gap g_i (orbit is periodic, so wins wrap).
   Reports, per config, the worst delegate:
     - g_i * 1000 / (S0/s_i)   = the gap as a multiple of the MEAN gap x1000
       (target: < 2000  <=>  g_i < 2x mean  <=>  the bound holds with the
        peak-vs-gap slack; < 2000 strongly = bound true, and HOW MUCH below 2
        is the margin)
     - g_i * s_i * 1000 / S0   = the predicted deficit peak x1000/S0 (compare to
       the directly-measured max c_i to validate  peak <= g_i*s_i)
     - directly-measured max c_i * 1000 / S0  (cross-check)

   Run:  PATH=$HOME/.opam/rocq/bin:$PATH \
         rocq compile -R ../theories SwrrSpec mtf_interwin_gap.v *)

Require Import SwrrSpec.SwrrSpec.
Require Import SwrrSpec.SwrrMtf.
From Stdlib Require Import List ZArith Lia.
Import ListNotations.
Open Scope Z_scope.

Definition mk (i:nat)(s:Z) : delegate_state := mkDelegateState i s 0.
Definition S0 (st:state) := total_stake st.

(* run the orbit, returning the winner-id sequence (front = first tick) and
   the running max |c| over the orbit (cross-check). *)
Fixpoint win_seq (n:nat)(st:state)(maxc:Z) : (list nat * Z) :=
  let mc := fold_right (fun d acc => Z.max acc (d_credit d)) maxc st in
  match n with
  | O => ([], mc)
  | S k => match tick_mtf st with
           | Some (w, st') => let '(ws, m) := win_seq k st' mc in (w :: ws, m)
           | None => ([], mc)
           end
  end.

(* positions (0-indexed) at which id [w] appears in the winner sequence *)
Fixpoint positions (w:nat)(i:nat)(l:list nat) : list nat :=
  match l with
  | [] => []
  | x :: r => if Nat.eqb x w then i :: positions w (S i) r
              else positions w (S i) r
  end.

(* max CYCLIC gap between consecutive positions in a sorted list, period [per].
   gaps = p1-p0, p2-p1, ..., and the wrap (p0 + per - plast). *)
Definition max_cyclic_gap (per:Z)(ps:list Z) : Z :=
  match ps with
  | [] => 0
  | p0 :: _ =>
      let fix go (prev:Z)(rest:list Z) : Z :=
        match rest with
        | [] => p0 + per - prev               (* wrap gap *)
        | q :: r => Z.max (q - prev) (go q r)
        end
      in go p0 (tl ps)
  end.

Definition znat (n:nat) : Z := Z.of_nat n.

(* per-delegate gap report for one delegate record [d], given winner seq [ws]
   and period [per]:  (s_i, g_i, 1000*g_i/(per/s_i), 1000*g_i*s_i/per) *)
Definition gap_of (per:Z)(ws:list nat)(d:delegate_state) : Z*Z*Z*Z :=
  let s := d_stake d in
  let ps := map znat (positions (d_id d) 0 ws) in
  let g := max_cyclic_gap per ps in
  let mean := per / s in
  (s, g, (if Z.gtb mean 0 then 1000 * g / mean else 0), 1000 * g * s / per).

(* worst delegate by (1000*g/mean): scan all, keep the max of that ratio,
   reporting its full tuple plus the orbit max c (x1000/S0). *)
Definition report (st:state) : (Z*Z*Z*Z) * Z :=
  let s0 := S0 st in
  let '(ws, maxc) := win_seq (Z.to_nat s0) st (-1000000) in
  let tuples := map (gap_of s0 ws) st in
  let worst := fold_right (fun t acc =>
                 let '(_,_,r,_) := t in let '(_,_,ra,_) := acc in
                 if Z.gtb r ra then t else acc) (0,0,0,0) tuples in
  (worst, 1000 * maxc / s0).

(* ---- configs spanning the regimes ---- *)
Fixpoint bigs (k:nat)(s:Z) : state :=
  match k with O => [] | S j => mk (100+j) s :: bigs j s end.
Fixpoint tinies (k:nat) : state :=
  match k with O => [] | S j => mk j 1 :: tinies j end.
Definition cfg (b:nat)(s:Z)(t:nat) : state := bigs b s ++ tinies t.

(* report = ((s_worst, g_worst, 1000*g/mean, 1000*g*s/S0), 1000*maxc/S0) *)
(* equal clusters + tinies (cont. 93 near-2 family) *)
Compute (report (cfg 3 17 17)).
Compute (report (cfg 4 13 26)).
Compute (report (cfg 6 9 36)).
(* distinct singletons (the hard regime) *)
Compute (report [mk 0 8; mk 1 7; mk 2 6; mk 3 5; mk 4 4; mk 5 3; mk 6 2; mk 7 1]).
Compute (report ([mk 100 19; mk 101 18; mk 102 17] ++ tinies 18)).
Compute (report [mk 0 12; mk 1 11; mk 2 6; mk 3 5; mk 4 4; mk 5 3; mk 6 2; mk 7 1]).
(* one big distinct + distinct smalls *)
Compute (report [mk 0 20; mk 1 5; mk 2 4; mk 3 3; mk 4 2; mk 5 1]).
(* pure equal cluster *)
Compute (report (bigs 6 5)).
(* all stake-1 round robin *)
Compute (report (tinies 12)).
(* graded D=10 *)
Compute (report [mk 0 10; mk 1 9; mk 2 8; mk 3 7; mk 4 6; mk 5 5; mk 6 4; mk 7 3; mk 8 2; mk 9 1]).

(* ---- DECISIVE SWEEP: pure equal clusters of growing size k (stake 5).
   Does g*s/S0 -> 2 (proxy too loose, MTF advantage lost) or stay < 2-margin?
   And does the ACTUAL c-peak (maxc) stay near 1.46 (MTF) ? ---- *)
Compute (report (bigs 4 5)).
Compute (report (bigs 8 5)).
Compute (report (bigs 12 5)).
Compute (report (bigs 16 5)).
Compute (report (bigs 24 5)).
(* growing stake at fixed k=6 (finer-grained orbit) *)
Compute (report (bigs 6 11)).
Compute (report (bigs 6 23)).
(* equal cluster + many tinies: the cont.93 abstract->2 family, here on MTF *)
Compute (report (cfg 8 7 48)).
Compute (report (cfg 12 5 60)).
