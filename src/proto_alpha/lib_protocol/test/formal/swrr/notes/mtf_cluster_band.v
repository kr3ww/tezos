(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* mtf_cluster_band.v — cont. 94 verify-before-proving screen for the
   MTF-recency-fairness candidate C94-A (the surviving F-02 opening per the
   cont. 93 directive: an MTF-tie-break-specific, NON-sorted invariant).

   Candidate C94-A (cluster-band): within any EQUAL-STAKE class, the credit
   spread  max_credit - min_credit  stays bounded ( < S0 ).  Rationale: MTF's
   anti-starvation tie-break round-robins equal-stake clusters fairly, so no
   member falls far behind the cluster mean -> no member individually reaches
   2*S0 (this is exactly why the proto ceiling is ~1.46*S0, cont. 92, while the
   abstract static order starves one cluster member to 2*S0, cont. 93 §5.4).

   This screen runs the REAL move-to-front transition [SwrrMtf.tick_mtf] (NOT a
   reimpl; screen-fidelity, [[feedback-screens-must-run-proto]]) over a full
   S0-orbit from clean genesis and measures, per config:
     - sup over the orbit of (max within-equal-stake-class credit spread)
       normalised x1000/S0  -- if this exceeds ~1000 (= S0) the candidate is
       FALSE on reachable states (cheap kill).
     - for cross-check: sup A2 (second-highest c+s) x1000/S0 and the
       at_most_one count, as in amortised_screen.v.

   Run:  PATH=$HOME/.opam/rocq/bin:$PATH \
         rocq compile -R ../theories SwrrSpec mtf_cluster_band.v *)

Require Import SwrrSpec.SwrrSpec.
Require Import SwrrSpec.SwrrMtf.
From Stdlib Require Import List ZArith Lia.
Import ListNotations.
Open Scope Z_scope.

Definition mk (i:nat)(s:Z) : delegate_state := mkDelegateState i s 0.
Definition S0 (st:state) := total_stake st.

(* augmented credits c+s *)
Definition augs (st:state) : list Z := map (fun d => d_credit d + d_stake d) st.

Fixpoint ins (x:Z)(l:list Z) : list Z :=
  match l with [] => [x] | y::r => if Z.geb x y then x::y::r else y::ins x r end.
Definition sort_desc (l:list Z) : list Z := fold_right ins [] l.
Definition nth0 (k:nat)(l:list Z) : Z := nth k l (-1000000).
Definition count_ge (t:Z)(l:list Z) : Z :=
  fold_right (fun x acc => if Z.geb x t then acc+1 else acc) 0 l.

(* ---- within-equal-stake-class credit spread ----
   For each distinct stake value present, the max minus the min credit over the
   delegates holding that stake.  We take the max over all classes. *)

Definition creds_of_stake (s:Z)(st:state) : list Z :=
  fold_right (fun d acc => if Z.eqb (d_stake d) s then d_credit d :: acc else acc)
             [] st.
Definition lmax (l:list Z) : Z := fold_right Z.max (-1000000) l.
Definition lmin (l:list Z) : Z := fold_right Z.min 1000000 l.
Definition class_spread (s:Z)(st:state) : Z :=
  let cs := creds_of_stake s st in lmax cs - lmin cs.

(* distinct stakes present (dedup) *)
Fixpoint distinct (l:list Z) : list Z :=
  match l with
  | [] => []
  | x::r => if existsb (Z.eqb x) r then distinct r else x :: distinct r
  end.
Definition stakes (st:state) : list Z := distinct (map d_stake st).

(* max class spread over all equal-stake classes of size >= 2
   (singleton classes have spread 0 trivially) *)
Definition max_class_spread (st:state) : Z :=
  fold_right (fun s acc => Z.max acc (class_spread s st)) 0 (stakes st).

(* class size of the stake held by delegate d, within st *)
Definition class_size (s:Z)(st:state) : Z :=
  fold_right (fun d acc => if Z.eqb (d_stake d) s then acc+1 else acc) 0 st.

(* top c+s achieved by a delegate whose equal-stake CLASS has >= 2 members
   (the multi-member-cluster delegates -- the ones the band constrains) *)
Definition top_aug_multi (st:state) : Z :=
  fold_right (fun d acc =>
    if Z.geb (class_size (d_stake d) st) 2
    then Z.max acc (d_credit d + d_stake d) else acc) (-1000000) st.
(* top c+s achieved by a SINGLETON-class delegate (band is vacuous for these) *)
Definition top_aug_single (st:state) : Z :=
  fold_right (fun d acc =>
    if Z.eqb (class_size (d_stake d) st) 1
    then Z.max acc (d_credit d + d_stake d) else acc) (-1000000) st.

(* one orbit scan accumulating suprema, stepping REAL tick_mtf *)
Record acc := mkAcc { aSpread:Z; aA2:Z; aCnt2:Z; aMulti:Z; aSingle:Z }.
Definition upd (st:state)(a:acc) : acc :=
  let s0 := S0 st in
  let A := augs st in let sd := sort_desc A in
  mkAcc (Z.max (aSpread a) (max_class_spread st))
        (Z.max (aA2 a) (nth0 1 sd))
        (Z.max (aCnt2 a) (count_ge (2*s0) A))
        (Z.max (aMulti a) (top_aug_multi st))
        (Z.max (aSingle a) (top_aug_single st)).
Fixpoint scan (n:nat)(st:state)(a:acc) : acc :=
  let a := upd st a in
  match n with
  | O => a
  | S k => match tick_mtf st with Some (_, st') => scan k st' a | None => a end
  end.

(* report: (1000*supSpread/S0, 1000*supA2/S0, supCnt>=2S0,
            1000*topAug_multiClass/S0, 1000*topAug_singletonClass/S0) *)
Definition report (st:state) : Z*Z*Z*Z*Z :=
  let s0 := S0 st in
  let a := scan (Z.to_nat s0) st (mkAcc 0 0 0 (-1000000) (-1000000)) in
  (1000 * aSpread a / s0, 1000 * aA2 a / s0, aCnt2 a,
   1000 * aMulti a / s0, 1000 * aSingle a / s0).

(* ---- configs: equal-stake clusters of various sizes + filler (the family
   that drives the ABSTRACT order to 2 per cont. 93; here on MTF) ---- *)
Fixpoint bigs (k:nat)(s:Z) : state :=
  match k with O => [] | S j => mk (100+j) s :: bigs j s end.
Fixpoint tinies (k:nat) : state :=
  match k with O => [] | S j => mk j 1 :: tinies j end.
Definition cfg (b:nat)(s:Z)(t:nat) : state := bigs b s ++ tinies t.

(* k equal near-cap bigs + many tinies (cont. 93's near-2 family), on MTF *)
Compute (let st := cfg 3 17 17 in (S0 st, report st)).   (* k=3  *)
Compute (let st := cfg 4 13 26 in (S0 st, report st)).   (* k=4  *)
Compute (let st := cfg 6 9  36 in (S0 st, report st)).   (* k=6  *)
Compute (let st := cfg 8 7  48 in (S0 st, report st)).   (* k=8  *)
Compute (let st := cfg 12 5 60 in (S0 st, report st)).   (* k=12 *)

(* pure equal cluster, no filler: D=k all equal stake -> S0 = k*s *)
Compute (let st := bigs 6 5 in (S0 st, report st)).
Compute (let st := bigs 8 5 in (S0 st, report st)).
Compute (let st := bigs 12 5 in (S0 st, report st)).

(* mixed multi-class: two equal clusters of different stake + tinies *)
Compute (let st := bigs 3 13 ++ bigs 3 7 ++ tinies 30 in (S0 st, report st)).

(* all-equal big D (pure round-robin stress) *)
Compute (let st := tinies 12 in (S0 st, report st)).  (* 12 stake-1 *)
Compute (let st := tinies 24 in (S0 st, report st)).  (* 24 stake-1 *)

(* DISTINCT big stakes = all singletons: band is VACUOUS, yet these are the
   worst case for the bound (cont. 93: distinct-stake abstract -> 1.68) *)
Compute (let st := [mk 100 19; mk 101 18; mk 102 17] ++ tinies 18 in (S0 st, report st)).
Compute (let st := [mk 0 8; mk 1 7; mk 2 6; mk 3 5; mk 4 4; mk 5 3; mk 6 2; mk 7 1; mk 8 1] in (S0 st, report st)).
