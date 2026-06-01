(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* sweep_nearcap.v — cont. 92: reconcile max-CREDIT (c) vs max-AUGMENTED (c+s)
   on the REAL tick_mtf, and probe the near-cap limit (3 bigs with s/S0 -> 1/3,
   long orbit) to find whether sup augmented ceilings below 2·S0 or approaches it.

   Run: PATH=$HOME/.opam/rocq/bin:$PATH rocq compile -R ../theories SwrrSpec sweep_nearcap.v *)

Require Import SwrrSpec.SwrrSpec.
Require Import SwrrSpec.SwrrMtf.
From Stdlib Require Import List ZArith Lia.
Import ListNotations.
Open Scope Z_scope.

Definition mk (i:nat)(s:Z) : delegate_state := mkDelegateState i s 0.
Definition creds (st:state) : list Z := map d_credit st.
Definition augs (st:state) : list Z := map (fun d => d_credit d + d_stake d) st.
Definition lmax (l:list Z) : Z := fold_right Z.max (-1000000) l.
Definition count_ge (t:Z)(l:list Z) : Z :=
  fold_right (fun x acc => if Z.geb x t then acc+1 else acc) 0 l.
Definition S0 (st:state) := total_stake st.

(* (sup credit c, sup augmented c+s, sup cnt aug>=2S0) over one orbit *)
Fixpoint scan (n:nat)(st:state)(bc ba c2:Z) : Z*Z*Z :=
  let bc := Z.max bc (lmax (creds st)) in
  let ba := Z.max ba (lmax (augs st)) in
  let c2 := Z.max c2 (count_ge (2 * S0 st) (augs st)) in
  match n with O => (bc,ba,c2)
  | S k => match tick_mtf st with Some (_, st') => scan k st' bc ba c2 | None => (bc,ba,c2) end end.
Definition rep (st:state) : Z*Z*Z :=
  let s0 := S0 st in let '(bc,ba,c2) := scan (Z.to_nat s0) st (-1) (-1) 0 in
  (1000*bc/s0, 1000*ba/s0, c2).

Fixpoint tinies (k:nat) : state := match k with O => [] | S j => mk j 1 :: tinies j end.
Fixpoint bigs (k:nat)(s:Z) : state := match k with O => [] | S j => mk (200+j) s :: bigs j s end.
Definition cfg (b:nat)(s:Z)(t:nat) : state := bigs b s ++ tinies t.

(* (1000*supC/S0, 1000*supAug/S0, cnt) ; push s/S0 -> 1/3 *)
Compute (S0 (cfg 3 100 30), rep (cfg 3 100 30)).   (* s/S0=0.303 *)
Compute (S0 (cfg 3 100 12), rep (cfg 3 100 12)).   (* s/S0=0.320 *)
Compute (S0 (cfg 3 100 6),  rep (cfg 3 100 6)).    (* s/S0=0.327 *)
Compute (S0 (cfg 3 100 3),  rep (cfg 3 100 3)).    (* s/S0=0.330 *)
Compute (S0 (cfg 3 200 12), rep (cfg 3 200 12)).   (* longer orbit, s/S0=0.328 *)
Compute (S0 (cfg 3 300 9),  rep (cfg 3 300 9)).    (* s/S0=0.331 *)
(* a few with bigs strictly < cap but big orbit *)
Compute (S0 (cfg 3 50 60), rep (cfg 3 50 60)).
Compute (S0 (cfg 3 70 90), rep (cfg 3 70 90)).
