(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* distinct_stake_ce.v — exhibit a reachable state where ONE delegate exceeds
   the optimal/EDF "condition" c <= S0 (equivalently c+s <= S0, the cluster-band
   / optimal_le_S0 bound) while ALL delegates have PAIRWISE-DISTINCT stakes.

   CORRECTION (cont. 102, 2026-06-08): the families screened here (descending
   staircases, near-cap leader + tail, near-tie consecutive) cap at c+s = S0,
   which led to an OVER-GENERALISED conclusion "distinct stakes => c+s <= S0".
   That is FALSE: the distinct GEOMETRIC ladder (1,10,100,1000,10000,100000)
   (mult=1, D=6) reaches c = 1.334*S0 (see notes/charac2.v), and with x5
   multiplicity 2.045*S0 (notes/skew_check.v). The data below is correct for
   ITS families; the generalisation is not. The credit ceiling is governed by
   the number of geometric scales (~H(D)), not by distinctness. See STATUS.md
   Trust root (cont. 102 characterization).*)
(*

   Purpose (for a colleague): the cluster-band invariant (cont. 94, C94-A:
   within an equal-stake class max_credit - min_credit <= S0) is VACUOUS on
   distinct stakes, and the EDF optimal schedule keeps c <= S0 — yet the proto
   max-deficit rule pushes one distinct-stake delegate strictly above S0.  So
   the residual F-02 difficulty lives in the distinct-stake regime, NOT in the
   equal-stake clusters the band already controls.

   Runs BOTH the abstract [tick] and the proto move-to-front [tick_mtf] (real
   transitions; screen-fidelity, [[feedback-screens-must-run-proto]]) over a
   full S0-orbit from clean genesis (all credits 0), and reports the
   orbit-wide max single credit + the witness state achieving it.

   Run:  PATH=$HOME/.opam/rocq/bin:$PATH \
         rocq compile -R ../theories SwrrSpec distinct_stake_ce.v *)

Require Import SwrrSpec.SwrrSpec.
Require Import SwrrSpec.SwrrMtf.
From Stdlib Require Import List ZArith Lia.
Import ListNotations.
Open Scope Z_scope.

Definition mk (i:nat)(s:Z) : delegate_state := mkDelegateState i s 0.
Definition S0 (st:state) := total_stake st.

(* sanity predicates we want the witness config to satisfy *)
Fixpoint all_distinct (l:list Z) : bool :=
  match l with
  | [] => true
  | x::r => negb (existsb (Z.eqb x) r) && all_distinct r
  end.
Definition stakes (st:state) : list Z := map d_stake st.
Definition distinct_stakes (st:state) : bool := all_distinct (stakes st).
(* max_stake_third: 3*s_i <= S0 for every i *)
Definition third_ok (st:state) : bool :=
  let s0 := S0 st in
  forallb (fun d => Z.leb (3 * d_stake d) s0) st.

(* orbit scan over a chosen transition; track the max single credit and the
   state that achieves it, plus the tick index. *)
Definition lmaxc (st:state) : Z :=
  fold_right (fun d acc => Z.max acc (d_credit d)) (-1000000) st.

Record best := mkBest { bC:Z; bSt:state; bIdx:nat }.
Definition step_best (idx:nat)(st:state)(b:best) : best :=
  let m := lmaxc st in
  if Z.gtb m (bC b) then mkBest m st idx else b.

(* generic orbit scan parameterised by the transition function [trans] *)
Fixpoint scan (trans : state -> option (delegate * state))
              (n idx:nat)(st:state)(b:best) : best :=
  let b := step_best idx st b in
  match n with
  | O => b
  | S k => match trans st with
           | Some (_, st') => scan trans k (S idx) st' b
           | None => b
           end
  end.

Definition run (trans : state -> option (delegate * state))
               (st:state) : Z * Z * nat * state :=
  let s0 := S0 st in
  let b := scan trans (Z.to_nat s0) 0%nat st (mkBest (-1000000) [] 0%nat) in
  (* (1000*maxC/S0, maxC, tick index, witness state) *)
  (1000 * bC b / s0, bC b, bIdx b, bSt b).

(* ---- a small ALL-DISTINCT-stakes config: stakes 1..7, S0 = 28.
   distinct ✓ ; max_stake_third: 3*7 = 21 <= 28 ✓ ---- *)
Definition c1 : state := [mk 0 7; mk 1 6; mk 2 5; mk 3 4; mk 4 3; mk 5 2; mk 6 1].

Compute (S0 c1, distinct_stakes c1, third_ok c1).
Compute (0%nat, run (tick Nat.leb) c1).
Compute (1%nat, run tick_mtf c1).

(* a second all-distinct config nearer the cap: stakes 9,8,7,6,5,4,3,2,1 ;
   S0 = 45 ; 3*9 = 27 <= 45 ✓ *)
Definition c2 : state :=
  [mk 0 9; mk 1 8; mk 2 7; mk 3 6; mk 4 5; mk 5 4; mk 6 3; mk 7 2; mk 8 1].
Compute (S0 c2, distinct_stakes c2, third_ok c2).
Compute (0%nat, run (tick Nat.leb) c2).
Compute (1%nat, run tick_mtf c2).

(* a distinct config with a near-cap leader: stakes 10,9,2,1 ; S0=22 ;
   3*10=30 > 22 VIOLATES third — kept only to show the cap is load-bearing.
   For a third-respecting near-cap distinct config use stakes 7,6,5,4,3,2,1
   (=c1) or scale.  Here: 9,8,7,4 ; S0=28 ; 3*9=27<=28 ✓ ; distinct ✓ *)
Definition c3 : state := [mk 0 9; mk 1 8; mk 2 7; mk 3 4].
Compute (S0 c3, distinct_stakes c3, third_ok c3).
Compute (0%nat, run (tick Nat.leb) c3).
Compute (1%nat, run tick_mtf c3).

(* ---- near-cap leader + DISTINCT small tail [L;1;2;...;m] (all pairwise
   distinct as long as L > m).  This is the regime that drives the bound
   above S0: a near-third leader starved by many small distinct fillers.
   We report (1000*max(c+s)/S0) to test the "c+s <= S0" condition directly. ----*)
Fixpoint tail (m:nat) : state :=   (* stakes 1,2,...,m at ids 1..m *)
  match m with O => [] | S j => mk (S j) (Z.of_nat (S j)) :: tail j end.
Definition lead (L:Z)(m:nat) : state := mk 0 L :: tail m.

(* augmented-credit version of the orbit scan: track sup of (c+s) *)
Definition lmax_aug (st:state) : Z :=
  fold_right (fun d acc => Z.max acc (d_credit d + d_stake d)) (-1000000) st.
Fixpoint scan_aug (trans:state->option(delegate*state))(n:nat)(st:state)(m:Z) : Z :=
  let m := Z.max m (lmax_aug st) in
  match n with O => m
  | S k => match trans st with Some(_,st') => scan_aug trans k st' m | None => m end
  end.
Definition aug_ratio (trans:state->option(delegate*state))(st:state) : Z :=
  let s0 := S0 st in 1000 * scan_aug trans (Z.to_nat s0) st (-1000000) / s0.

(* report per config: (S0, distinct?, third?, 1000*sup(c+s)/S0 abstract,
   same for tick_mtf).  >1000 means a delegate exceeds c+s = S0. *)
Definition rep_aug (st:state) : Z*bool*bool*Z*Z :=
  (S0 st, distinct_stakes st, third_ok st,
   aug_ratio (tick Nat.leb) st, aug_ratio tick_mtf st).

Compute rep_aug (lead 10 6).   (* S0=31, w_L~.32 *)
Compute rep_aug (lead 14 8).   (* S0=50 *)
Compute rep_aug (lead 18 10).  (* S0=73 *)
Compute rep_aug (lead 25 12).  (* S0=103 *)
Compute rep_aug (lead 35 15).  (* S0=155 *)

(* push the leader to the cap (w_L -> 1/3): tail 1..m sum = m(m+1)/2,
   third allows L <= sum (since 3L <= L+sum <=> 2L <= sum). *)
Compute rep_aug (lead 21 6).   (* sum tail=21, L=21 -> w=1/2 VIOLATES third (3*21=63>42) *)
Compute rep_aug (lead 60 15).  (* sum=120, 3*60=180<=180 ✓ boundary, w=1/3 *)
Compute rep_aug (lead 90 18).  (* sum=171, 3*90=270>261 VIOLATES *)
Compute rep_aug (lead 78 18).  (* sum=171, 3*78=234<=249 ✓, w~.31 *)

(* the cont. 94 config: THREE distinct bigs 19,18,17 + 18 EQUAL stake-1 tinies
   (NOT all-distinct: the tinies share stake 1).  This is where 1.21 appears. *)
Fixpoint tinies (k:nat) : state :=
  match k with O => [] | S j => mk (200+j) 1 :: tinies j end.
Definition c94 : state := [mk 100 19; mk 101 18; mk 102 17] ++ tinies 18.
Compute rep_aug c94.   (* distinct? should be FALSE (tinies tie) *)

(* same bigs but tail made ALL-DISTINCT (1,2,...,18 instead of 1x18) *)
Definition c94d : state := [mk 100 40; mk 101 39; mk 102 38] ++ tail 18.
Compute rep_aug c94d.  (* distinct? TRUE *)

(* ADVERSARIAL: distinct stakes that nevertheless produce c+s TIES.
   cont. 93: "the separating regime is unequal stakes that still produce
   priority (c+s) ties."  A near-tie cluster of DISTINCT-but-close bigs can
   mimic the equal-cluster starvation.  If any of these exceeds 1000 we HAVE
   the requested all-distinct CE above c+s = S0. *)
(* several distinct-but-consecutive bigs (act like a near-tie cluster) + distinct tail *)
Definition nt1 : state := [mk 0 23; mk 1 22; mk 2 21; mk 3 20] ++ tail 12.   (* S0=86+78? check third *)
Definition nt2 : state := [mk 0 17; mk 1 16; mk 2 15; mk 3 14; mk 4 13] ++ tail 10.
Definition nt3 : state := [mk 0 30; mk 1 29; mk 2 28] ++ tail 20.
(* many consecutive distinct stakes, no tiny tail (pure near-cluster staircase scaled) *)
Fixpoint runfrom (cnt:nat)(hi:Z) : state :=  (* cnt distinct stakes hi,hi-1,... *)
  match cnt with
  | O => []
  | S j => mk (Z.to_nat hi) hi :: runfrom j (hi-1)
  end.
Definition nt4 : state := runfrom 15 24.   (* stakes 24..10, 15 distinct, near-cluster *)
Definition nt5 : state := runfrom 15 44.   (* stakes 44..30, bigger scale *)
Compute rep_aug nt1.
Compute rep_aug nt2.
Compute rep_aug nt3.
Compute rep_aug nt4.
Compute rep_aug nt5.

(* which delegate achieves the 1208 peak in c94? (run tracks max single credit) *)
Compute (2%nat, run tick_mtf c94).
Compute (3%nat, run (tick Nat.leb) c94).

(* gcd / scale-invariance: 2x c94 has gcd(stakes)=2, S0=144.  If the credit
   bound were sensitive to S0/gcd, the ratio would change.  Scaling all stakes
   by g scales every credit by g and S0 by g, so c+s < 2*S0 is identical for
   (s_i) and (s_i/g): the gcd reduction is a WLOG normalisation, not a lever. *)
Definition c94x2 : state := [mk 100 38; mk 101 36; mk 102 34]
  ++ map (fun d => mk (d_id d) (2 * d_stake d)) (tinies 18).
Compute rep_aug c94x2.   (* expect S0=144, ratio = 1208 (same as c94) *)
