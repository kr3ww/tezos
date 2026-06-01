(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* verify_drift.v — cont. 92 verify-before-proving check of the WEIGHTED-ENERGY
   drift identity (hand-derived):

       d/dn [ Sum_i c_i^2 / s_i ]  =  (S0 / s_w) * (S0 - s_w - 2 c_w)

   where w = winner (argmax c+s), c_w its credit BEFORE the tick.  For an
   EQUAL-stake profile (all s_i = s, S0 = D·s) this is integer-clean:

       Delta( Sum_i c_i^2 )  =  S0 * (S0 - s - 2 c_w).

   We check the integer form on the REAL tick_mtf, every step of an orbit.
   If [check_orbit cfg = true] for all configs, the drift derivation is
   validated (the sign analysis: Phi decreases iff c_w >= (S0 - s)/2).

   Run: PATH=$HOME/.opam/rocq/bin:$PATH rocq compile -R ../theories SwrrSpec verify_drift.v *)

Require Import SwrrSpec.SwrrSpec.
Require Import SwrrSpec.SwrrMtf.
From Stdlib Require Import List ZArith Lia Bool.
Import ListNotations.
Open Scope Z_scope.

Definition mk (i:nat)(s:Z) : delegate_state := mkDelegateState i s 0.
Definition E (st:state) : Z := fold_right (fun d acc => d_credit d * d_credit d + acc) 0 st.
Definition S0 (st:state) := total_stake st.
Definition cred_of (w:nat)(st:state) : Z :=
  fold_right (fun d acc => if Nat.eqb (d_id d) w then d_credit d else acc) 0 st.
Definition stake_of (w:nat)(st:state) : Z :=
  fold_right (fun d acc => if Nat.eqb (d_id d) w then d_stake d else acc) 0 st.

(* one-step check: DeltaE == S0*(S0 - s_w - 2 c_w) on the real tick_mtf *)
Definition step_ok (st:state) : bool :=
  match tick_mtf st with
  | None => true
  | Some (w, st') =>
      let s0 := S0 st in let sw := stake_of w st in let cw := cred_of w st in
      Z.eqb (E st' - E st) (s0 * (s0 - sw - 2 * cw))
  end.

Fixpoint check_orbit (n:nat)(st:state) : bool :=
  match n with
  | O => step_ok st
  | S k => step_ok st && match tick_mtf st with
                         | Some (_, st') => check_orbit k st' | None => true end
  end.
Definition chk (st:state) : bool := check_orbit (Z.to_nat (S0 st)) st.

Fixpoint mkeq (k:nat)(s:Z) : state := match k with O => [] | S j => mk j s :: mkeq j s end.

(* --- general-stake unweighted-energy identity:
       DeltaE == 2*Sum(c_i s_i) - 2*S0*P1 + Sum(s_i^2) + S0^2,  P1 = max(c+s) --- *)
Definition sumcs (st:state) : Z := fold_right (fun d acc => d_credit d * d_stake d + acc) 0 st.
Definition sumss (st:state) : Z := fold_right (fun d acc => d_stake d * d_stake d + acc) 0 st.
Definition P1 (st:state) : Z := fold_right (fun d acc => Z.max (d_credit d + d_stake d) acc) (-1000000) st.
Definition step_ok_gen (st:state) : bool :=
  match tick_mtf st with None => true
  | Some (_, st') => let s0 := S0 st in
      Z.eqb (E st' - E st) (2 * sumcs st - 2 * s0 * P1 st + sumss st + s0 * s0) end.
Fixpoint chk_gen_o (n:nat)(st:state) : bool :=
  match n with O => step_ok_gen st
  | S k => step_ok_gen st && match tick_mtf st with Some (_,st') => chk_gen_o k st' | None => true end end.
Definition chkg (st:state) : bool := chk_gen_o (Z.to_nat (S0 st)) st.
Fixpoint tinies (k:nat) : state := match k with O => [] | S j => mk j 1 :: tinies j end.
Fixpoint bigs (k:nat)(s:Z) : state := match k with O => [] | S j => mk (200+j) s :: bigs j s end.
Compute (chkg (bigs 3 20 ++ tinies 24)).
Compute (chkg (bigs 3 100 ++ tinies 30)).
Compute (chkg [mk 0 8; mk 1 7; mk 2 6; mk 3 5; mk 4 4; mk 5 3; mk 6 2; mk 7 1]).
Compute (chkg (bigs 2 14 ++ tinies 14)).

(* equal-stake configs of various D and s *)
Compute (chk (mkeq 6 1)).
Compute (chk (mkeq 6 3)).
Compute (chk (mkeq 7 5)).
Compute (chk (mkeq 10 2)).
Compute (chk (mkeq 12 7)).
Compute (chk (mkeq 9 4)).
Compute (chk (mkeq 5 11)).
