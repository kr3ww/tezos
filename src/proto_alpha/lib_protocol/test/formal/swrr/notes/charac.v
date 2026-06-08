(*****************************************************************************)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*****************************************************************************)
Require Import SwrrSpec.SwrrSpec. From Stdlib Require Import List ZArith Lia.
Import ListNotations. Open Scope Z_scope.
Definition mk (i:nat)(s:Z) := mkDelegateState i s 0.
Definition S0 (st:state) := total_stake st.
Definition maxc (st:state) := fold_right (fun d a => Z.max a (d_credit d)) (-1000000) st.
Fixpoint copies (k:nat)(base:nat)(s:Z) : state :=
  match k with O => [] | S j => mk (base+j) s :: copies j base s end.
(* max over distinct stake values of (multiplicity * stake) = max class total *)
Fixpoint distinct (l:list Z) : list Z :=
  match l with [] => [] | x::r => if existsb (Z.eqb x) r then distinct r else x::distinct r end.
Definition classtot (s:Z)(st:state) := fold_right (fun d a => if Z.eqb (d_stake d) s then a + d_stake d else a) 0 st.
Definition max_classtot (st:state) :=
  fold_right (fun s a => Z.max a (classtot s st)) 0 (distinct (map d_stake st)).
Fixpoint scanmax (n:nat)(st:state)(m:Z) : Z :=
  let m := Z.max m (maxc st) in
  match n with O => m | S k => match tick Nat.leb st with Some(_,st')=>scanmax k st' m|None=>m end end.
Definition rep (st:state) :=
  (* (S0, 1000*maxc/S0, 1000*max_classtot/S0) *)
  (S0 st, 1000 * scanmax (S (Z.to_nat (S0 st))) st (-1000000) / S0 st,
   1000 * max_classtot st / S0 st).
(* (A) homogeneous *)
Compute rep (copies 12 0 1).
Compute rep (copies 30 0 1).
(* (B) multiplicity sweep on (1,10,100) x m *)
Definition lad3 (m:nat) := copies m 0 1 ++ copies m 100 10 ++ copies m 200 100.
Compute rep (lad3 1).
Compute rep (lad3 3).
Compute rep (lad3 5).
Compute rep (lad3 10).
Compute rep (lad3 20).
