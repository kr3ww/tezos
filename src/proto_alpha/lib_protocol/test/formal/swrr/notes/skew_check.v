(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

Require Import SwrrSpec.SwrrSpec. Require Import SwrrSpec.SwrrMtf.
From Stdlib Require Import List ZArith Lia. Import ListNotations. Open Scope Z_scope.
Definition mk (i:nat)(s:Z) := mkDelegateState i s 0.
Definition S0 (st:state) := total_stake st.
Definition third_ok (st:state) := forallb (fun d => Z.leb (3*d_stake d) (S0 st)) st.
Definition maxc (st:state) := fold_right (fun d a => Z.max a (d_credit d)) (-1000000) st.
Definition minc (st:state) := fold_right (fun d a => Z.min a (d_credit d)) 1000000 st.
Definition cnt2 (st:state) := fold_right (fun d a => if Z.geb (d_credit d + d_stake d) (2*S0 st) then a+1 else a) 0 st.
Record acc := mk_a { aMax:Z; aMin:Z; aCnt:Z }.
Fixpoint scan (trans:state->option(delegate*state))(n:nat)(st:state)(a:acc) : acc :=
  let a := mk_a (Z.max (aMax a) (maxc st)) (Z.min (aMin a) (minc st)) (Z.max (aCnt a) (cnt2 st)) in
  match n with O => a | S k => match trans st with Some(_,st')=>scan trans k st' a|None=>a end end.
Definition rep (trans:state->option(delegate*state))(st:state) :=
  let a := scan trans (S (Z.to_nat (S0 st))) st (mk_a (-1000000) 1000000 0) in
  (1000 * aMax a / S0 st, 1000 * aMin a / S0 st, aCnt a).  (* (1000*maxc/S0, 1000*minc/S0, #c+s>=2S0) *)
(* k copies of stake s, with distinct ids base, base+1, ... *)
Fixpoint copies (k:nat)(base:nat)(s:Z) : state :=
  match k with O => [] | S j => mk (base+j) s :: copies j base s end.
(* (1,10,100,1000,10000,100000) x5 : D=30, S0 = 5*111111 = 555555 *)
Definition cfg : state :=
  copies 5 0 1 ++ copies 5 5 10 ++ copies 5 10 100
  ++ copies 5 15 1000 ++ copies 5 20 10000 ++ copies 5 25 100000.
Compute (S0 cfg, third_ok cfg).
Compute (rep (tick Nat.leb) cfg).   (* abstract static order *)
Compute (rep tick_mtf cfg).          (* proto move-to-front *)

(* ---- witness extraction on a SMALL fast cluster config (same structure) ---- *)
Definition sumc (st:state) := fold_right (fun d a => d_credit d + a) 0 st.
Record best := mk_b { bC:Z; bSt:state; bIdx:nat }.
Fixpoint scanw (trans:state->option(delegate*state))(n idx:nat)(st:state)(b:best) : best :=
  let b := if Z.gtb (maxc st) (bC b) then mk_b (maxc st) st idx else b in
  match n with O => b | S k => match trans st with Some(_,st')=>scanw trans k (S idx) st' b|None=>b end end.
Definition runw (trans:state->option(delegate*state))(st:state) :=
  let b := scanw trans (S (Z.to_nat (S0 st))) 0%nat st (mk_b (-1000000) [] 0%nat) in
  (* (1000*maxc/S0, maxc, tick, Sum credits at witness [must be 0], witness) *)
  (1000*bC b/S0 st, bC b, bIdx b, sumc (bSt b), bSt b).
Definition c3 : state := copies 5 0 1 ++ copies 5 5 10 ++ copies 5 10 100.  (* S0=555 *)
Compute (S0 c3, third_ok c3).
Compute (rep (tick Nat.leb) c3).
Compute (runw (tick Nat.leb) c3).
