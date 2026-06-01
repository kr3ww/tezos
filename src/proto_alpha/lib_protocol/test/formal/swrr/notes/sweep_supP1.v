(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* sweep_supP1.v — cont. 92: map sup(max augmented)/S0 over the 3-big family
   on the REAL tick_mtf, to find the true ceiling (the 3/2 conjecture is
   already FALSE: cfg 3 20 24 reaches 1.571·S0).  Question: does it stay
   bounded away from 2·S0 (margin -> crude proof) or creep to 2·S0 (tight)?

   Run: PATH=$HOME/.opam/rocq/bin:$PATH rocq compile -R ../theories SwrrSpec sweep_supP1.v *)

Require Import SwrrSpec.SwrrSpec.
Require Import SwrrSpec.SwrrMtf.
From Stdlib Require Import List ZArith Lia.
Import ListNotations.
Open Scope Z_scope.

Definition mk (i:nat)(s:Z) : delegate_state := mkDelegateState i s 0.
Definition augs (st:state) : list Z := map (fun d => d_credit d + d_stake d) st.
Definition lmax (l:list Z) : Z := fold_right Z.max (-1000000) l.
Definition count_ge (t:Z)(l:list Z) : Z :=
  fold_right (fun x acc => if Z.geb x t then acc+1 else acc) 0 l.
Definition S0 (st:state) := total_stake st.

Fixpoint scan (n:nat)(st:state)(b1 c2:Z) : Z*Z :=
  let A := augs st in let s0 := S0 st in
  let b1 := Z.max b1 (lmax A) in
  let c2 := Z.max c2 (count_ge (2*s0) A) in
  match n with O => (b1,c2)
  | S k => match tick_mtf st with Some (_, st') => scan k st' b1 c2 | None => (b1,c2) end end.
(* (1000*supP1/S0, sup cnt aug>=2S0) over one orbit *)
Definition rep (st:state) : Z*Z :=
  let s0 := S0 st in let '(b1,c2) := scan (Z.to_nat s0) st (-1) 0 in (1000*b1/s0, c2).

Fixpoint tinies (k:nat) : state := match k with O => [] | S j => mk j 1 :: tinies j end.
Fixpoint bigs (k:nat)(s:Z) : state := match k with O => [] | S j => mk (200+j) s :: bigs j s end.
Definition cfg (b:nat)(s:Z)(t:nat) : state := bigs b s ++ tinies t.

(* 3 bigs of stake s, t tinies.  Sweep s with t fixed-ish; keep s <= S0/3
   i.e. s <= (3s+t)/3 i.e. always true; cap is automatically satisfied since
   3s <= 3s+t = S0.  (Exactly-cap means t=0.) *)

(* vary s at t = 30 *)
Compute (rep (cfg 3 12 30)).
Compute (rep (cfg 3 16 30)).
Compute (rep (cfg 3 20 30)).
Compute (rep (cfg 3 24 30)).
Compute (rep (cfg 3 28 30)).
Compute (rep (cfg 3 40 30)).
Compute (rep (cfg 3 60 30)).
Compute (rep (cfg 3 100 30)).
(* vary s at t = 60 *)
Compute (rep (cfg 3 20 60)).
Compute (rep (cfg 3 30 60)).
Compute (rep (cfg 3 45 60)).
Compute (rep (cfg 3 90 60)).
(* vary t at s = 20 *)
Compute (rep (cfg 3 20 6)).
Compute (rep (cfg 3 20 12)).
Compute (rep (cfg 3 20 24)).
Compute (rep (cfg 3 20 48)).
Compute (rep (cfg 3 20 96)).
(* 2 bigs family *)
Compute (rep (cfg 2 20 20)).
Compute (rep (cfg 2 20 40)).
Compute (rep (cfg 2 30 30)).
(* 4 and 5 bigs *)
Compute (rep (cfg 4 15 30)).
Compute (rep (cfg 5 12 30)).
(* extreme ratio: 3 bigs huge vs many tinies (still cap-ok since cap=S0/3) *)
Compute (rep (cfg 3 30 6)).
Compute (rep (cfg 3 30 3)).
