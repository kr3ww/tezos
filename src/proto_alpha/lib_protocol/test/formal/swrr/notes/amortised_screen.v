(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* amortised_screen.v — cont. 92 verify-before-proving screen for the
   AMORTISED-over-the-S0-period attack on F-02 (the loser branch P2 < 2*S0).

   Runs the REAL proto move-to-front transition [SwrrMtf.tick_mtf] (NOT a
   hand reimplementation — screen-fidelity, [[feedback-screens-must-run-proto]])
   over a full S0-orbit from a clean entry, and measures candidate global /
   amortised potentials to see whether any stays below the threshold that
   would force [max c < 2*S0] (equivalently P2 < 2*S0).

   Measured per config, over the whole orbit (n = 0 .. S0):
     - sup P1, sup P2   (top-two AUGMENTED credits c+s; ×1000/S0)
     - sup #{a_i >= 2*S0}   (the at_most_one COUNT — must stay <= 1)
     - sup #{a_i >= S0}
     - sup Sum_i max(0,a_i)        (total positive augmented; ×1000/S0)
     - sup Sum_i a_i^2  (ENERGY; ×1000/S0^2)
   plus a step-by-step (P1,P2,P3) trace for the worst config to read off the
   second-highest recurrence empirically.

   Run:  PATH=$HOME/.opam/rocq/bin:$PATH \
         rocq compile -R ../theories SwrrSpec amortised_screen.v *)

Require Import SwrrSpec.SwrrSpec.
Require Import SwrrSpec.SwrrMtf.
From Stdlib Require Import List ZArith Lia.
Import ListNotations.
Open Scope Z_scope.

Definition mk (i:nat)(s:Z) : delegate_state := mkDelegateState i s 0.

(* augmented credits c+s of a state *)
Definition augs (st:state) : list Z := map (fun d => d_credit d + d_stake d) st.

(* insert into a descending list (insertion sort step) *)
Fixpoint ins (x:Z)(l:list Z) : list Z :=
  match l with
  | [] => [x]
  | y::r => if Z.geb x y then x::y::r else y::ins x r
  end.
Definition sort_desc (l:list Z) : list Z := fold_right ins [] l.

Definition nth0 (k:nat)(l:list Z) : Z := nth k l (-1000000).

(* top-three augmented (descending) *)
Definition top3 (st:state) : Z*Z*Z :=
  let s := sort_desc (augs st) in (nth0 0 s, nth0 1 s, nth0 2 s).

Definition count_ge (t:Z)(l:list Z) : Z :=
  fold_right (fun x acc => if Z.geb x t then acc+1 else acc) 0 l.
Definition sum_pos (l:list Z) : Z :=
  fold_right (fun x acc => (if Z.gtb x 0 then x else 0) + acc) 0 l.
Definition sum_sq (l:list Z) : Z :=
  fold_right (fun x acc => x*x + acc) 0 l.

Definition S0 (st:state) := total_stake st.

(* one orbit scan accumulating the suprema, stepping the REAL tick_mtf *)
Record acc := mkAcc { aP1:Z; aP2:Z; aCnt2:Z; aCnt1:Z; aSumPos:Z; aEnergy:Z }.

Definition upd (st:state)(a:acc) : acc :=
  let s0 := S0 st in
  let A := augs st in
  let sd := sort_desc A in
  let p1 := nth0 0 sd in let p2 := nth0 1 sd in
  mkAcc (Z.max (aP1 a) p1) (Z.max (aP2 a) p2)
        (Z.max (aCnt2 a) (count_ge (2*s0) A))
        (Z.max (aCnt1 a) (count_ge s0 A))
        (Z.max (aSumPos a) (sum_pos A))
        (Z.max (aEnergy a) (sum_sq A)).

Fixpoint scan_mtf (n:nat)(st:state)(a:acc) : acc :=
  let a := upd st a in
  match n with
  | O => a
  | S k => match tick_mtf st with
           | Some (_, st') => scan_mtf k st' a
           | None => a
           end
  end.

(* report: (1000*supP1/S0, 1000*supP2/S0, supCnt>=2S0, supCnt>=S0,
            1000*supSumPos/S0, 1000*supEnergy/S0^2) *)
Definition report_mtf (st:state) : Z*Z*Z*Z*Z*Z :=
  let s0 := S0 st in
  let a := scan_mtf (Z.to_nat s0) st (mkAcc 0 0 0 0 0 0) in
  (1000*aP1 a / s0, 1000*aP2 a / s0, aCnt2 a, aCnt1 a,
   1000*aSumPos a / s0, 1000*aEnergy a / (s0*s0)).

(* ---- adversarial configs, D = 6..14, near-cap pairs/triples + tiny ---- *)
Definition c6a := [mk 0 19; mk 1 19; mk 2 19; mk 3 1; mk 4 1; mk 5 1].
Definition c6b := [mk 0 9; mk 1 4; mk 2 4; mk 3 4; mk 4 3; mk 5 3].
Definition c10 := [mk 0 10; mk 1 10; mk 2 10; mk 3 1; mk 4 1; mk 5 1; mk 6 1; mk 7 1; mk 8 1; mk 9 1].
Definition c12 := [mk 0 12; mk 1 12; mk 2 12; mk 3 1; mk 4 1; mk 5 1; mk 6 1; mk 7 1; mk 8 1; mk 9 1; mk 10 1; mk 11 1].
Definition c14 := [mk 0 13; mk 1 13; mk 2 13; mk 3 1; mk 4 1; mk 5 1; mk 6 1; mk 7 1; mk 8 1; mk 9 1; mk 10 1; mk 11 1; mk 12 1; mk 13 1].

Compute (report_mtf c6a).
Compute (report_mtf c6b).
Compute (report_mtf c10).
Compute (report_mtf c12).
Compute (report_mtf c14).

(* ---- step-by-step top-3 augmented trace for the worst config ---- *)
Fixpoint trace3 (n:nat)(st:state) : list (Z*Z*Z) :=
  let t := top3 st in
  match n with
  | O => [t]
  | S k => match tick_mtf st with
           | Some (_, st') => t :: trace3 k st'
           | None => [t]
           end
  end.

Compute (S0 c12).            (* orbit length *)
Compute (trace3 45 c12).

(* ---- D-trend: k near-cap delegates + many tiny, push D up ---- *)
Fixpoint bigs (k:nat)(s:Z) : state :=
  match k with O => [] | S j => mk (100+j) s :: bigs j s end.
Fixpoint tinies (k:nat) : state :=
  match k with O => [] | S j => mk j 1 :: tinies j end.
(* D = b + t delegates: [b] of stake [s] (cap-respecting) + [t] of stake 1 *)
Definition cfg (b:nat)(s:Z)(t:nat) : state := bigs b s ++ tinies t.

(* D=20: 3 big (stake ~ S0/3) + 17 tiny *)
Compute (let st := cfg 3 17 17 in (S0 st, report_mtf st)).
(* D=30 *)
Compute (let st := cfg 3 26 26 in (S0 st, report_mtf st)).
(* D=50 *)
Compute (let st := cfg 3 46 46 in (S0 st, report_mtf st)).
(* D=20, two big halves (stake S0/2-ish split over 2) + tinies *)
Compute (let st := cfg 2 9 18 in (S0 st, report_mtf st)).
(* many medium delegates (no tiny): D=12 all stake 1 -> S0=12 *)
Compute (let st := tinies 12 in (S0 st, report_mtf st)).
(* graded stakes D=9 *)
Compute (let st := [mk 0 8; mk 1 7; mk 2 6; mk 3 5; mk 4 4; mk 5 3; mk 6 2; mk 7 1; mk 8 1] in (S0 st, report_mtf st)).
