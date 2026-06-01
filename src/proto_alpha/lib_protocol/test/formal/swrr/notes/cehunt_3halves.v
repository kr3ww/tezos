(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* cehunt_3halves.v — cont. 92 adversarial CE-hunt for the candidate UNIFORM
   bound on the real proto move-to-front rule:

       max augmented (c+s)  <  (3/2)·S0      [P1 < 1.5·S0]

   If TRUE uniformly it closes F-02 directly (a uniform M < c·S0 with c<2
   gives at_most_one with count 0; P_CHARACTERIZATION.md §3).  Empirically
   (amortised_screen.v) sup P1 asymptotes at exactly 1.5·S0 for the 3-cap-
   delegate family; this screen tries to BREAK it.

   Runs the REAL [SwrrMtf.tick_mtf] over a full S0-orbit from each clean entry.
   Reports per config: (S0, 1000·supP1/S0, 1000·supP2/S0, #steps where P1>=1.5S0,
   sup#{aug>=2S0}).  Any first field of column-2 > 1500 is a counterexample.

   Run: PATH=$HOME/.opam/rocq/bin:$PATH \
        rocq compile -R ../theories SwrrSpec cehunt_3halves.v *)

Require Import SwrrSpec.SwrrSpec.
Require Import SwrrSpec.SwrrMtf.
From Stdlib Require Import List ZArith Lia.
Import ListNotations.
Open Scope Z_scope.

Definition mk (i:nat)(s:Z) : delegate_state := mkDelegateState i s 0.
Definition augs (st:state) : list Z := map (fun d => d_credit d + d_stake d) st.
Definition lmax (l:list Z) : Z := fold_right Z.max (-1000000) l.
Definition l2 (l:list Z) : Z :=  (* second max *)
  let m := lmax l in
  fold_right (fun x acc => if Z.ltb x m then Z.max x acc else acc) (-1000000) l.
Definition count_ge (t:Z)(l:list Z) : Z :=
  fold_right (fun x acc => if Z.geb x t then acc+1 else acc) 0 l.
Definition S0 (st:state) := total_stake st.

(* over an orbit: (sup P1, sup P2, # steps P1 >= 1.5 S0, sup cnt aug>=2S0) *)
Fixpoint scan (n:nat)(st:state)(b1 b2 hits c2:Z) : Z*Z*Z*Z :=
  let A := augs st in let s0 := S0 st in
  let p1 := lmax A in let p2 := l2 A in
  let b1 := Z.max b1 p1 in let b2 := Z.max b2 p2 in
  let hits := if Z.geb (2*p1) (3*s0) then hits+1 else hits in
  let c2 := Z.max c2 (count_ge (2*s0) A) in
  match n with
  | O => (b1,b2,hits,c2)
  | S k => match tick_mtf st with
           | Some (_, st') => scan k st' b1 b2 hits c2 | None => (b1,b2,hits,c2) end
  end.
Definition rep (st:state) : Z*Z*Z*Z*Z :=
  let s0 := S0 st in
  let '(b1,b2,h,c2) := scan (Z.to_nat s0) st (-1) (-1) 0 0 in
  (s0, 1000*b1/s0, 1000*b2/s0, h, c2).

(* helpers to build families *)
Fixpoint tinies (k:nat) : state := match k with O => [] | S j => mk j 1 :: tinies j end.
Fixpoint bigs (k:nat)(s:Z) : state := match k with O => [] | S j => mk (200+j) s :: bigs j s end.
Definition cfg (b:nat)(s:Z)(t:nat) : state := bigs b s ++ tinies t.

(* === battery: vary #bigs, big-stake (at/below cap), #tinies, gradings === *)
(* 3 cap delegates + tinies, several D *)
Compute (rep (cfg 3 17 17)).   (* S0=68 cap=22 *)
Compute (rep (cfg 3 20 24)).   (* S0=84 cap=28: bigs below cap *)
Compute (rep (cfg 3 22 22)).   (* S0=88 cap=29 *)
Compute (rep (cfg 3 10 50)).   (* lots of tinies *)
(* 2 cap delegates *)
Compute (rep (cfg 2 9 18)).
Compute (rep (cfg 2 14 14)).
Compute (rep (cfg 2 20 20)).
(* 4 bigs (each < S0/3) *)
Compute (rep (cfg 4 10 20)).   (* S0=60 cap=20 *)
Compute (rep (cfg 4 14 24)).
(* unequal bigs: one near cap + two medium + tinies *)
Compute (rep ([mk 0 20; mk 1 12; mk 2 12; mk 3 12] ++ tinies 6)).  (* S0=68 *)
Compute (rep ([mk 0 25; mk 1 25; mk 2 24] ++ tinies 26)).          (* S0=100 *)
Compute (rep ([mk 0 30; mk 1 30; mk 2 29; mk 3 1] ++ tinies 9)).
(* graded geometric *)
Compute (rep [mk 0 8; mk 1 7; mk 2 6; mk 3 5; mk 4 4; mk 5 3; mk 6 2; mk 7 1; mk 8 1]).
Compute (rep [mk 0 16; mk 1 8; mk 2 8; mk 3 4; mk 4 4; mk 5 4; mk 6 2; mk 7 2; mk 8 2; mk 9 2; mk 10 1; mk 11 1]).
(* near-cap pair very different from tinies *)
Compute (rep ([mk 0 33; mk 1 33; mk 2 33] ++ tinies 1)).           (* S0=100 exactly cap *)
Compute (rep ([mk 0 33; mk 1 33; mk 2 32; mk 3 1; mk 4 1] ++ tinies 0)).
(* 3 cap + a few mediums + tinies *)
Compute (rep ([mk 0 30; mk 1 30; mk 2 30; mk 3 5; mk 4 5] ++ tinies 10)).  (* S0=110 *)
Compute (rep ([mk 0 33; mk 1 33; mk 2 33; mk 3 11; mk 4 11; mk 5 11] ++ tinies 11)).
