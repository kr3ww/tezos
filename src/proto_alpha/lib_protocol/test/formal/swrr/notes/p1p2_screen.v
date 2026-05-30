(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* p1p2_screen.v — cont. 86 verify-before-proving screen for the candidate
   sufficient invariant

       P1 + P2 < 3·S0      (P1 >= P2 = top-two AUGMENTED credits c+s)

   SUFFICIENT for [at_most_one_near2S0]:  P2 <= P1  =>  2·P2 <= P1+P2 < 3·S0
   =>  P2 < 1.5·S0 < 2·S0  =>  (losers_below_iff_at_most_one) at_most_one.

   This screen runs the REAL model: [tick order] iterated via a local copy of
   the [state_at_step] recursion, with CONCRETE static orders (ord_lt / ord_gt)
   — NOT a hand-reimplemented transition (screen-fidelity, cont. 86).  It is a
   reproducible artifact; it is NOT in _CoqProject (Compute-only, no proof
   obligations land in the build).

   Run:  PATH=$HOME/.opam/rocq/bin:$PATH \
         rocq compile -R ../theories SwrrSpec p1p2_screen.v

   RESULT (cont. 86).  Across D=6..14, near-cap pairs/triples plus many tiny
   delegates, BOTH static orders, over a full S0-orbit from a clean entry:
       sup (P1+P2)/S0  ~= 2.266     (threshold 3.000 — margin ~0.73·S0)
       sup  P2   /S0   ~= 1.133     (threshold 2.000)
   So the candidate is TRUE with comfortable margin and SUFFICIENT — the best-
   characterised sufficient invariant to date (cf. P_CHARACTERIZATION.md §4:
   c+2s is harder-than-goal, bounded_gap has no true instance; THIS one is
   true on reachable states).  But it does NOT CLOSE: the one-tick map sends
   the winner's augmented to P1-S0+s_w and grows each loser's by s_d, so the
   NEW (P1',P2') depends on the whole sorted profile (lower ranks rotate up as
   the winner collapses) — it is not closed in (P1,P2).  An inductive proof
   needs a whole-profile potential = the same O(D) wall (cont. 69/83).
   Hence: notes-only, no theory scaffolding (cont. 83 precedent). *)

Require Import SwrrSpec.SwrrSpec.
From Stdlib Require Import List ZArith Lia.
Import ListNotations.
Open Scope Z_scope.

Definition ord_lt (a b : delegate) : bool := Nat.ltb a b.
Definition ord_gt (a b : delegate) : bool := Nat.ltb b a.
Definition mk (i:nat)(s:Z) : delegate_state := mkDelegateState i s 0.

Fixpoint top2 (l:list Z)(m1 m2:Z) : Z*Z :=
  match l with
  | [] => (m1,m2)
  | x::r => if Z.geb x m1 then top2 r x m1
            else if Z.geb x m2 then top2 r m1 x else top2 r m1 m2 end.
Definition aug (st:state) : list Z := map (fun d => d_credit d + d_stake d) st.
Definition P12 (st:state) : Z*Z :=
  match aug st with
  | x::y::r => if Z.geb x y then top2 r x y else top2 r y x | _ => (0,0) end.
Definition S0 (st:state) := total_stake st.

Fixpoint scan (ord:delegate->delegate->bool)(n:nat)(st:state)(bs bp:Z) : Z*Z :=
  let '(p1,p2) := P12 st in
  let bs := Z.max bs (p1+p2) in let bp := Z.max bp p2 in
  match n with O => (bs,bp)
  | S k => match tick ord st with
           | Some (_, st') => scan ord k st' bs bp | None => (bs,bp) end end.

(* (1000*sup(P1+P2)/S0, 1000*sup(P2)/S0) over a full S0-orbit *)
Definition report (ord:delegate->delegate->bool)(st:state) : Z*Z :=
  let '(bs,bp) := scan ord (Z.to_nat (S0 st)) st 0 0 in
  (1000*bs / S0 st, 1000*bp / S0 st).

(* worst observed: 2266/1133 at the D=6/D=10 near-cap-triple configs below *)
Definition c4  := [mk 0 19; mk 1 19; mk 2 19; mk 3 1; mk 4 1; mk 5 1].
Definition d4  := [mk 0 10; mk 1 10; mk 2 10; mk 3 1; mk 4 1; mk 5 1; mk 6 1; mk 7 1; mk 8 1; mk 9 1].
Definition d5  := [mk 0 12; mk 1 12; mk 2 12; mk 3 1; mk 4 1; mk 5 1; mk 6 1; mk 7 1; mk 8 1; mk 9 1; mk 10 1; mk 11 1].

Compute (report ord_gt c4).   (* (2266, 1133)  <- worst observed *)
Compute (report ord_lt d4).   (* (2216, 1108) *)
Compute (report ord_gt d4).   (* (2216, 1108) *)
Compute (report ord_gt d5).   (* (2266, 1133)  <- worst observed *)
