(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* mtf_recency_distinct.v — cont. 95 verify-before-proving screen.

   QUESTION (raised cont. 94 follow-up): the credit-SORTED phantom is FALSE in
   general (mtf_list_not_credit_sorted, CE stA = [1,1,3,3,3] — a CLUSTERED
   config).  Does the MTF recency order (= list order, winner-to-front) coincide
   with the credit order in the ALL-DISTINCT-STAKE regime (mainnet mult=1, the
   singleton regime that cont. 94 pinned as the residual locus)?

   If YES (0 descents), credit-sorted lives for singletons -> a possible lever
   for the hard (singleton) half of F-02.  Sufficiency would still need the
   consecutive-credit gap < S0, so we measure that too.

   Runs the REAL [SwrrMtf.tick_mtf] (screen-fidelity), clean genesis, full
   S0-orbit.  Measures per config:
     - sup #descents : positions i with creds_in_list_order[i] > [i+1]
       (0 over the whole orbit  <=>  recency order = credit order, ascending)
     - sup max descent magnitude  (x1000/S0)
     - sup max consecutive gap in the SORTED-ascending credit list (x1000/S0)
       (if < 1000 = S0 AND #descents=0, that is the sufficiency signal)

   Run:  PATH=$HOME/.opam/rocq/bin:$PATH \
         rocq compile -R ../theories SwrrSpec mtf_recency_distinct.v *)

Require Import SwrrSpec.SwrrSpec.
Require Import SwrrSpec.SwrrMtf.
From Stdlib Require Import List ZArith Lia.
Import ListNotations.
Open Scope Z_scope.

Definition mk (i:nat)(s:Z) : delegate_state := mkDelegateState i s 0.
Definition S0 (st:state) := total_stake st.

(* credits in list (= recency) order, front first *)
Definition creds_listorder (st:state) : list Z := map d_credit st.

(* #adjacent descents: positions where c[i] > c[i+1] (violations of
   ascending = front-lowest = recency-equals-credit order) *)
Fixpoint descents (l:list Z) : Z :=
  match l with
  | x :: (y :: _) as r => (if Z.gtb x y then 1 else 0) + descents r
  | _ => 0
  end.
(* max adjacent descent magnitude (x - next when x > next), else 0 *)
Fixpoint max_desc (l:list Z) : Z :=
  match l with
  | x :: (y :: _) as r => Z.max (if Z.gtb x y then x - y else 0) (max_desc r)
  | _ => 0
  end.

(* ascending insertion sort, then max consecutive gap *)
Fixpoint insa (x:Z)(l:list Z) : list Z :=
  match l with [] => [x] | y::r => if Z.leb x y then x::y::r else y::insa x r end.
Definition sort_asc (l:list Z) : list Z := fold_right insa [] l.
Fixpoint max_gap (l:list Z) : Z :=
  match l with
  | x :: (y :: _) as r => Z.max (y - x) (max_gap r)
  | _ => 0
  end.

Record acc := mkAcc { aDesc:Z; aMag:Z; aGap:Z }.
Definition upd (st:state)(a:acc) : acc :=
  let cl := creds_listorder st in
  mkAcc (Z.max (aDesc a) (descents cl))
        (Z.max (aMag a) (max_desc cl))
        (Z.max (aGap a) (max_gap (sort_asc cl))).
Fixpoint scan (n:nat)(st:state)(a:acc) : acc :=
  let a := upd st a in
  match n with
  | O => a
  | S k => match tick_mtf st with Some (_, st') => scan k st' a | None => a end
  end.

(* report: (sup #descents, 1000*supDescMag/S0, 1000*supSortedGap/S0) *)
Definition report (st:state) : Z*Z*Z :=
  let s0 := S0 st in
  let a := scan (Z.to_nat s0) st (mkAcc 0 0 0) in
  (aDesc a, 1000 * aMag a / s0, 1000 * aGap a / s0).

(* ---- ALL-DISTINCT-STAKE configs (singleton regime) ---- *)
(* graded D=8 *)
Compute (let st := [mk 0 8; mk 1 7; mk 2 6; mk 3 5; mk 4 4; mk 5 3; mk 6 2; mk 7 1] in (S0 st, report st)).
(* graded D=6 *)
Compute (let st := [mk 0 6; mk 1 5; mk 2 4; mk 3 3; mk 4 2; mk 5 1] in (S0 st, report st)).
(* one big distinct + distinct smalls, D=6 *)
Compute (let st := [mk 0 20; mk 1 5; mk 2 4; mk 3 3; mk 4 2; mk 5 1] in (S0 st, report st)).
(* three distinct bigs (cont. 93 distinct-saturate-1.68 family) + distinct mids *)
Compute (let st := [mk 0 19; mk 1 18; mk 2 17; mk 3 5; mk 4 3; mk 5 2; mk 6 1] in (S0 st, report st)).
(* near-arithmetic distinct D=10 *)
Compute (let st := [mk 0 10; mk 1 9; mk 2 8; mk 3 7; mk 4 6; mk 5 5; mk 6 4; mk 7 3; mk 8 2; mk 9 1] in (S0 st, report st)).
(* coprime-ish distinct D=7 (irregular orbit) *)
Compute (let st := [mk 0 13; mk 1 11; mk 2 7; mk 3 5; mk 4 3; mk 5 2; mk 6 1] in (S0 st, report st)).
(* two close-but-distinct bigs + distinct tail, D=8 *)
Compute (let st := [mk 0 12; mk 1 11; mk 2 6; mk 3 5; mk 4 4; mk 5 3; mk 6 2; mk 7 1] in (S0 st, report st)).

(* CONTROL: the known clustered CE (should show descents > 0) *)
Compute (let st := [mk 0 1; mk 1 1; mk 2 3; mk 3 3; mk 4 3] in (S0 st, report st)).
