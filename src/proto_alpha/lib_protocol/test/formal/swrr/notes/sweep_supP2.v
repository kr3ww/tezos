(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* sweep_supP2.v — cont. 92: sup of the SECOND-highest augmented credit
   (sorted, ties counted) on the REAL tick_mtf over the worst 3-big family.
   This is THE residual quantity for F-02: the winner branch P1 is free
   (max_credit_step_winner_free), so the bound reduces to P2 < 2·S0
   (losers_below_iff_at_most_one).  Knowing sup P2 fixes the real margin.

   Run: PATH=$HOME/.opam/rocq/bin:$PATH rocq compile -R ../theories SwrrSpec sweep_supP2.v *)

Require Import SwrrSpec.SwrrSpec.
Require Import SwrrSpec.SwrrMtf.
From Stdlib Require Import List ZArith Lia.
Import ListNotations.
Open Scope Z_scope.

Definition mk (i:nat)(s:Z) : delegate_state := mkDelegateState i s 0.
Definition augs (st:state) : list Z := map (fun d => d_credit d + d_stake d) st.
Fixpoint ins (x:Z)(l:list Z) : list Z :=
  match l with [] => [x] | y::r => if Z.geb x y then x::y::r else y::ins x r end.
Definition sortd (l:list Z) : list Z := fold_right ins [] l.
Definition snd_max (l:list Z) : Z := nth 1 (sortd l) (-1000000).
Definition S0 (st:state) := total_stake st.

Fixpoint scan (n:nat)(st:state)(b2:Z) : Z :=
  let b2 := Z.max b2 (snd_max (augs st)) in
  match n with O => b2
  | S k => match tick_mtf st with Some (_, st') => scan k st' b2 | None => b2 end end.
Definition rep (st:state) : Z := 1000 * scan (Z.to_nat (S0 st)) st (-1000000) / S0 st.

Fixpoint tinies (k:nat) : state := match k with O => [] | S j => mk j 1 :: tinies j end.
Fixpoint bigs (k:nat)(s:Z) : state := match k with O => [] | S j => mk (200+j) s :: bigs j s end.
Definition cfg (b:nat)(s:Z)(t:nat) : state := bigs b s ++ tinies t.

(* 1000*supP2/S0 over the worst near-cap configs *)
Compute (rep (cfg 3 100 30)).
Compute (rep (cfg 3 100 12)).
Compute (rep (cfg 3 200 12)).
Compute (rep (cfg 3 300 9)).
Compute (rep (cfg 3 60 30)).
Compute (rep (cfg 3 40 30)).
Compute (rep (cfg 2 20 20)).
Compute (rep (cfg 4 15 30)).
Compute (rep (cfg 3 50 60)).
Compute (rep (cfg 3 70 90)).
(* 3 cap-exactly symmetric (t=0) *)
Compute (rep (cfg 3 10 0)).
Compute (rep (cfg 3 33 1)).

(* --- does A2 creep toward 2*S0, or asymptote? push tinies & D --- *)
Compute (rep (cfg 3 80 20)).    (* the proto ceiling witness; expect ~1461 *)
Compute (rep (cfg 3 80 40)).
Compute (rep (cfg 3 80 80)).
Compute (rep (cfg 3 200 60)).
Compute (rep (cfg 3 500 30)).
Compute (rep (cfg 3 500 100)).
Compute (rep (cfg 2 100 50)).
Compute (rep (cfg 4 80 40)).
