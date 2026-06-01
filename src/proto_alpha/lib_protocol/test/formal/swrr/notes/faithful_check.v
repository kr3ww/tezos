(* faithful_check.v — cont. 92: does tick_mtf match the REAL proto on the
   proto probe's own ceiling witness [1;1;1;1;62;62;62;62]?
   Proto probe reports: max|c|/S0=1.2302, A1/S0=1.5517, A2/S0=1.2302 (S0=252).
   If tick_mtf agrees -> faithful; the higher numbers on many-tinies configs are
   genuine under-exploration of the proto probe (D<=8 cap). *)
Require Import SwrrSpec.SwrrSpec. Require Import SwrrSpec.SwrrMtf.
From Stdlib Require Import List ZArith Lia. Import ListNotations. Open Scope Z_scope.
Definition mk (i:nat)(s:Z) : delegate_state := mkDelegateState i s 0.
Definition absz (x:Z) := Z.max x (-x).
Definition creds (st:state) := map d_credit st.
Definition augs (st:state) := map (fun d => d_credit d + d_stake d) st.
Definition lmax (l:list Z) := fold_right Z.max (-1000000) l.
Fixpoint ins (x:Z)(l:list Z) := match l with []=>[x]|y::r=>if Z.geb x y then x::y::r else y::ins x r end.
Definition snd_max (l:list Z) := nth 1 (fold_right ins [] l) (-1000000).
Definition S0 (st:state) := total_stake st.
Fixpoint scan (n:nat)(st:state)(bc ba b2:Z) : Z*Z*Z :=
  let bc := Z.max bc (lmax (map absz (creds st))) in
  let ba := Z.max ba (lmax (augs st)) in
  let b2 := Z.max b2 (snd_max (augs st)) in
  match n with O => (bc,ba,b2)
  | S k => match tick_mtf st with Some (_,st')=>scan k st' bc ba b2|None=>(bc,ba,b2) end end.
Definition rep (st:state) :=
  let s0 := S0 st in let '(bc,ba,b2):=scan (Z.to_nat s0) st 0 (-1) (-1) in
  (1000*bc/s0, 1000*ba/s0, 1000*b2/s0).
Definition w := [mk 0 1; mk 1 1; mk 2 1; mk 3 1; mk 4 62; mk 5 62; mk 6 62; mk 7 62].
Compute (S0 w, rep w).   (* expect ~ (252, (1230, 1551, 1230)) if faithful *)
