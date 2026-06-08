(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

Require Import SwrrSpec.SwrrSpec. From Stdlib Require Import List ZArith Lia.
Import ListNotations. Open Scope Z_scope.
Definition mk (i:nat)(s:Z) := mkDelegateState i s 0.
Definition sentinel := mkDelegateState 999%nat 0 (-1000000).
Definition S0 (st:state) := total_stake st.
Definition argmaxc (st:state) : delegate_state :=
  fold_right (fun d acc => if Z.gtb (d_credit d) (d_credit acc) then d else acc) sentinel st.
Definition cnt2 (st:state) := fold_right (fun d a => if Z.geb (d_credit d + d_stake d) (2*S0 st) then a+1 else a) 0 st.
Definition sumc (st:state) := fold_right (fun d a => d_credit d + a) 0 st.
Fixpoint copies (k:nat)(base:nat)(s:Z) : state :=
  match k with O => [] | S j => mk (base+j) s :: copies j base s end.
Definition cfg : state :=
  copies 5 0 1 ++ copies 5 5 10 ++ copies 5 10 100
  ++ copies 5 15 1000 ++ copies 5 20 10000 ++ copies 5 25 100000.
Record best := mk_b { bD:delegate_state; bCnt:Z; bSum:Z }.
Fixpoint scanw (n:nat)(st:state)(b:best) : best :=
  let m := argmaxc st in
  let b := if Z.gtb (d_credit m) (d_credit (bD b)) then mk_b m (cnt2 st) (sumc st) else b in
  match n with O => b | S k => match tick Nat.leb st with Some(_,st')=>scanw k st' b|None=>b end end.
Definition b := scanw (S (Z.to_nat (S0 cfg))) cfg (mk_b sentinel 0 0).
Compute (bD b, 1000 * d_credit (bD b) / S0 cfg, bCnt b, bSum b).
