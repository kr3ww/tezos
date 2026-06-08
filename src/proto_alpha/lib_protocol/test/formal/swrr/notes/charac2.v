(* SPDX-License-Identifier: MIT *)
Require Import SwrrSpec.SwrrSpec. From Stdlib Require Import List ZArith Lia.
Import ListNotations. Open Scope Z_scope.
Definition mk (i:nat)(s:Z) := mkDelegateState i s 0.
Definition S0 (st:state) := total_stake st.
Definition maxc (st:state) := fold_right (fun d a => Z.max a (d_credit d)) (-1000000) st.
Fixpoint scanmax (n:nat)(st:state)(m:Z) : Z :=
  let m := Z.max m (maxc st) in
  match n with O => m | S k => match tick Nat.leb st with Some(_,st')=>scanmax k st' m|None=>m end end.
Definition rep (st:state) := (S0 st, 1000 * scanmax (S (Z.to_nat (S0 st))) st (-1000000) / S0 st).
(* distinct 6-strata ladder, mult=1 *)
Definition d6 : state := [mk 0 1; mk 1 10; mk 2 100; mk 3 1000; mk 4 10000; mk 5 100000].
Compute rep d6.
