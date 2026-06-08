(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

Require Import SwrrSpec.SwrrSpec. From Stdlib Require Import List ZArith Lia.
Import ListNotations. Open Scope Z_scope.
Definition mk (i:nat)(s:Z) := mkDelegateState i s 0.
Definition S0 (st:state) := total_stake st.
Definition third_ok (st:state) := forallb (fun d => Z.leb (3*d_stake d) (S0 st)) st.
Definition maxc (st:state) := fold_right (fun d a => Z.max a (d_credit d)) (-1000000) st.
Definition sumc (st:state) := fold_right (fun d a => d_credit d + a) 0 st.
Definition cnt2 (st:state) := fold_right (fun d a => if Z.geb (d_credit d + d_stake d) (2*S0 st) then a+1 else a) 0 st.
Fixpoint copies (k:nat)(base:nat)(s:Z) : state :=
  match k with O => [] | S j => mk (base+j) s :: copies j base s end.
Record best := mk_b { bC:Z; bSt:state; bIdx:nat; bCnt:Z }.
Fixpoint scanw (n idx:nat)(st:state)(b:best) : best :=
  let b := if Z.gtb (maxc st) (bC b) then mk_b (maxc st) st idx (cnt2 st) else b in
  match n with O => b | S k => match tick Nat.leb st with Some(_,st')=>scanw k (S idx) st' b|None=>b end end.
Definition rep (st:state) :=
  let b := scanw (S (Z.to_nat (S0 st))) 0%nat st (mk_b (-1000000) [] 0%nat 0) in
  (* (S0, third_ok, 1000*maxc/S0, maxCnt2, Sum-at-witness) *)
  (S0 st, third_ok st, 1000 * bC b / S0 st, bCnt b, sumc (bSt b)).
Definition l4 : state := copies 5 0 1 ++ copies 5 5 10 ++ copies 5 10 100 ++ copies 5 15 1000.
Definition l5 : state := l4 ++ copies 5 20 10000.
Compute rep l4.   (* 4 strata, S0=5555 *)
Compute rep l5.   (* 5 strata, S0=55555 *)
