(******************************************************************************)
(*                                                                            *)
(* SPDX-License-Identifier: MIT                                               *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>       *)
(*                                                                            *)
(******************************************************************************)

(** SWRR harmonic SCREEN — verify-before-proving for [credit_upper_bound_harmonic]
    (C2): does the abstract-order max-deficit stay below H(D)·S0 UNCONDITIONALLY
    (no [max_stake_third] cap)?

    Component:  Protocol (SWRR) / formal spec — exploratory triage (C2)
    Invocation:
      dune exec src/proto_alpha/lib_protocol/test/formal/swrr/test/\
swrr_harmonic_screen.exe

    NOT a conformance test and NOT validation (CONFORMANCE_POLICY.md
    §"Exploratory screens must run the proto code being formalized").  It runs
    the CERTIFIED extraction [SwrrModel.tick] (the extracted Rocq spec — the
    abstract-order greedy max-deficit rule), NEVER a hand reimplementation —
    see [[feedback-screens-must-run-proto]].

    Question (verify-before-proving gate,
    [[feedback-verify-property-before-proving]]):
      We have c_i(n) = n·s_i − w_i·S0 = S0·lag_i, so
        max_d c_d < H(D)·S0   ⟺   max lag < H(D) = Σ_{k=1}^{D} 1/k.
      The conservation bound only gives lag < D−1.  Does the GREEDY rule
      actually keep max lag below the (much smaller) harmonic H(D), and
      UNCONDITIONALLY (the C2 target is the unconditional tightening of
      [credit_upper_bound_unconditional]'s (D−1)·S0)?  Find the family that
      maximises the ratio  sup_def / H(D);  any ratio ≥ 1 refutes the bound. *)

module SM = SwrrModel

let harmonic_number d =
  let h = ref 0.0 in
  for k = 1 to d do
    h := !h +. (1.0 /. float_of_int k)
  done ;
  !h

(* run one full S0-orbit of [SwrrModel.tick] from clean genesis; return
   sup_n max_d c_d / S0 (the realised deficit ratio). *)
let run_sup_def ?(order = SM.default_int_order) (stakes : int list) : float =
  let s0_int = List.fold_left ( + ) 0 stakes in
  let s0f = float_of_int s0_int in
  let st0 =
    List.mapi
      (fun i s -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero)
      stakes
  in
  let cfg = SM.make_config ~order ~r:(Z.of_int s0_int) () in
  let sup = ref neg_infinity in
  let record (st : SM.state) =
    let maxc = ref Z.zero in
    List.iter
      (fun (ds : SM.delegate_state) -> if Z.gt ds.d_credit !maxc then maxc := ds.d_credit)
      st ;
    let def = Z.to_float !maxc /. s0f in
    if def > !sup then sup := def
  in
  let st = ref st0 in
  record st0 ;
  for _ = 1 to s0_int do
    (match SM.tick cfg !st with None -> () | Some (_w, st') -> st := st') ;
    record !st
  done ;
  !sup

(* ---- partial-sum (sum-of-top-j) invariant discovery ----
   S_j(state) = sum of the j largest credits.  The standard harmonic-bound proof
   maintains an invariant S_j < f(j)·S0; we measure sup_n S_j/S0 per j to read off
   the tight f(j) and compare against candidates H_D - H_{j-1} and (D-j+? )/?. *)
let run_sup_topj ?(order = SM.default_int_order) (stakes : int list) : float array =
  let s0_int = List.fold_left ( + ) 0 stakes in
  let s0f = float_of_int s0_int in
  let d = List.length stakes in
  let st0 =
    List.mapi
      (fun i s -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero)
      stakes
  in
  let cfg = SM.make_config ~order ~r:(Z.of_int s0_int) () in
  let sup = Array.make (d + 1) neg_infinity in
  let record (st : SM.state) =
    let cs = List.map (fun (ds : SM.delegate_state) -> Z.to_float ds.d_credit) st in
    let cs = List.sort (fun a b -> compare b a) cs in
    let acc = ref 0.0 in
    List.iteri
      (fun k c ->
        acc := !acc +. c ;
        let j = k + 1 in
        let r = !acc /. s0f in
        if r > sup.(j) then sup.(j) <- r)
      cs
  in
  let st = ref st0 in
  record st0 ;
  for _ = 1 to s0_int do
    (match SM.tick cfg !st with None -> () | Some (_w, st') -> st := st') ;
    record !st
  done ;
  sup

let best_ratio = ref (0.0, "")

let report label stakes =
  let d = List.length stakes in
  let s0 = List.fold_left ( + ) 0 stakes in
  if s0 <= 0 then Printf.printf "  [SKIP empty] %s\n" label
  else begin
    let sup = run_sup_def stakes in
    let h = harmonic_number d in
    let ratio = sup /. h in
    let mx = List.fold_left max 0 stakes in
    let capped = 3 * mx <= s0 in
    if ratio > fst !best_ratio then best_ratio := (ratio, label) ;
    Printf.printf
      "  %-34s D=%-5d S0=%-8d sup_def=%.4f  H(D)=%.4f  ratio=%.4f  %s%s\n"
      label d s0 sup h ratio
      (if capped then "cap✓" else "cap✗")
      (if ratio >= 1.0 then "  *** BOUND BREAK (ratio>=1) ***" else "")
  end

(* ---- construction families ---- *)

let geometric_ladder ~scales ~mult =
  (* mult copies each of scales = [1; 10; 100; ...] — the cont. 100 CE shape *)
  List.concat_map (fun s -> Stdlib.List.init mult (fun _ -> s)) scales

let powers ~base ~n = Stdlib.List.init n (fun i -> int_of_float (base ** float_of_int i))

let () =
  Printf.printf
    "\n\
     ==== SWRR HARMONIC SCREEN (certified SwrrModel.tick, abstract order) ====\n\
    \  Question: does sup max-deficit stay < H(D)·S0 UNCONDITIONALLY?\n\
    \  c_i = S0·lag_i, so sup_def = max realised lag; bound is sup_def < H(D).\n\
    \  ratio = sup_def / H(D); ANY ratio >= 1 refutes credit_upper_bound_harmonic.\n" ;

  Printf.printf "\n  -- (A) the cont.100 / cont.102 CE family (geometric scales x mult) --\n" ;
  List.iter
    (fun (scales, mult) ->
      report
        (Printf.sprintf "(%s)x%d"
           (String.concat ","
              (List.map string_of_int scales)) mult)
        (geometric_ladder ~scales ~mult))
    [
      ([1; 10; 100], 20);
      ([1; 10; 100], 1);
      ([1; 10; 100; 1000; 10000; 100000], 1);
      ([1; 10; 100; 1000; 10000; 100000], 5);
      ([1; 10; 100; 1000; 10000], 5);
      ([1; 10; 100; 1000], 5);
      ([1; 10; 100; 1000; 10000; 100000; 1000000], 1);
    ] ;

  Printf.printf "\n  -- (B) homogeneous (always safe, (D-1)/D) sanity --\n" ;
  List.iter
    (fun d -> report (Printf.sprintf "%d equal" d) (Stdlib.List.init d (fun _ -> 1)))
    [2; 3; 5; 10; 30; 100] ;

  Printf.printf "\n  -- (C) pure geometric powers (no mult) — # scales = D --\n" ;
  List.iter
    (fun (base, n) -> report (Printf.sprintf "powers %.1f^0..%d" base (n - 1)) (powers ~base ~n))
    [(2.0, 6); (2.0, 10); (2.0, 14); (3.0, 6); (3.0, 9); (1.5, 12); (1.5, 20)] ;

  Printf.printf "\n  -- (D) harmonic stake vector s_i = round(C/i) (Adler worst shape) --\n" ;
  List.iter
    (fun (c, len) ->
      report
        (Printf.sprintf "harm C=%d len=%d" c len)
        (Stdlib.List.init len (fun i -> max 1 (int_of_float (Float.round (float_of_int c /. float_of_int (i + 1)))))))
    [(100, 20); (300, 40); (1000, 60); (5000, 100); (10000, 150)] ;

  Printf.printf
    "\n  -- (E) ridge: geometric scales x mult, sweep #scales and mult (max ratio) --\n" ;
  List.iter
    (fun nscales ->
      let scales = Stdlib.List.init nscales (fun i -> int_of_float (10.0 ** float_of_int i)) in
      List.iter
        (fun mult -> report (Printf.sprintf "%dscales x%d" nscales mult) (geometric_ladder ~scales ~mult))
        [1; 2; 3; 5; 8])
    [2; 3; 4; 5; 6; 7] ;

  Printf.printf
    "\n  -- (F) partial-sum invariant: sup_n S_j/S0 vs H_D - H_{j-1} (candidate RHS) --\n" ;
  let h_partial d j =
    (* H_D - H_{j-1} = sum_{k=j}^{D} 1/k *)
    let s = ref 0.0 in
    for k = j to d do
      s := !s +. (1.0 /. float_of_int k)
    done ;
    !s
  in
  List.iter
    (fun (label, stakes) ->
      let d = List.length stakes in
      let sup = run_sup_topj stakes in
      Printf.printf "  %s (D=%d):\n" label d ;
      let jmax = min d 8 in
      for j = 1 to jmax do
        Printf.printf "    j=%-2d  supS_j/S0=%.4f   H_D-H_{j-1}=%.4f   ratio=%.4f\n"
          j sup.(j) (h_partial d j) (sup.(j) /. h_partial d j)
      done)
    [
      ("(1,10,100,1000,10000,100000)x5", geometric_ladder ~scales:[1;10;100;1000;10000;100000] ~mult:5);
      ("7scales x2", geometric_ladder ~scales:(Stdlib.List.init 7 (fun i -> int_of_float (10.0 ** float_of_int i))) ~mult:2);
      ("powers 3.0^0..8", powers ~base:3.0 ~n:9);
      ("30 equal", Stdlib.List.init 30 (fun _ -> 1));
    ] ;

  Printf.printf
    "\n  -- (G) asymptote push: base-4 ladders x2, growing #scales (tight or loose?) --\n" ;
  List.iter
    (fun nscales ->
      let scales = Stdlib.List.init nscales (fun i -> int_of_float (4.0 ** float_of_int i)) in
      report (Printf.sprintf "base4 %dscales x2" nscales) (geometric_ladder ~scales ~mult:2))
    [4; 6; 8; 10; 11] ;

  Printf.printf
    "\n  -- (H) threshold-count decay: sup_n #{c_i >= theta*S0} for theta grid --\n" ;
  let run_threshold_counts (stakes : int list) thetas =
    let s0_int = List.fold_left ( + ) 0 stakes in
    let s0f = float_of_int s0_int in
    let st0 =
      List.mapi (fun i s -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero) stakes
    in
    let cfg = SM.make_config ~order:SM.default_int_order ~r:(Z.of_int s0_int) () in
    let sup = Array.make (Array.length thetas) 0 in
    let record (st : SM.state) =
      Array.iteri
        (fun k th ->
          let cnt =
            List.fold_left
              (fun a (ds : SM.delegate_state) -> if Z.to_float ds.d_credit /. s0f >= th then a + 1 else a)
              0 st
          in
          if cnt > sup.(k) then sup.(k) <- cnt)
        thetas
    in
    let st = ref st0 in
    record st0 ;
    for _ = 1 to s0_int do
      (match SM.tick cfg !st with None -> () | Some (_w, st') -> st := st') ;
      record !st
    done ;
    sup
  in
  let thetas = [| 0.5; 1.0; 1.5; 2.0; 2.5 |] in
  List.iter
    (fun (label, stakes) ->
      let d = List.length stakes in
      let sup = run_threshold_counts stakes thetas in
      Printf.printf "  %-32s D=%-4d  " label d ;
      Array.iteri (fun k th -> Printf.printf "#>=%.1fS0=%d  " th sup.(k)) thetas ;
      Printf.printf "\n")
    [
      ("(1..100000)x5", geometric_ladder ~scales:[1;10;100;1000;10000;100000] ~mult:5);
      ("7scales x2", geometric_ladder ~scales:(Stdlib.List.init 7 (fun i -> int_of_float (10.0 ** float_of_int i))) ~mult:2);
      ("base4 8scales x2", geometric_ladder ~scales:(Stdlib.List.init 8 (fun i -> int_of_float (4.0 ** float_of_int i))) ~mult:2);
      ("30 equal", Stdlib.List.init 30 (fun _ -> 1));
    ] ;

  Printf.printf
    "\n  -- (I) extremal profile: sorted credit/S0 vector AT the max-credit state --\n" ;
  let run_extremal_profile (stakes : int list) =
    let s0_int = List.fold_left ( + ) 0 stakes in
    let s0f = float_of_int s0_int in
    let st0 =
      List.mapi (fun i s -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero) stakes
    in
    let cfg = SM.make_config ~order:SM.default_int_order ~r:(Z.of_int s0_int) () in
    let best = ref neg_infinity and best_profile = ref [] in
    let record (st : SM.state) =
      let cs = List.map (fun (ds : SM.delegate_state) -> Z.to_float ds.d_credit /. s0f) st in
      let mx = List.fold_left Float.max neg_infinity cs in
      if mx > !best then (best := mx ; best_profile := List.sort (fun a b -> compare b a) cs)
    in
    let st = ref st0 in
    record st0 ;
    for _ = 1 to s0_int do
      (match SM.tick cfg !st with None -> () | Some (_w, st') -> st := st') ;
      record !st
    done ;
    !best_profile
  in
  List.iter
    (fun (label, stakes) ->
      let prof = run_extremal_profile stakes in
      Printf.printf "  %s (D=%d):\n    " label (List.length stakes) ;
      List.iteri (fun j c -> if j < 16 then Printf.printf "c(%d)=%+.3f " (j + 1) c) prof ;
      Printf.printf "\n")
    [
      ("(1..100000)x5", geometric_ladder ~scales:[1;10;100;1000;10000;100000] ~mult:5);
      ("7scales x2", geometric_ladder ~scales:(Stdlib.List.init 7 (fun i -> int_of_float (10.0 ** float_of_int i))) ~mult:2);
      ("base4 10scales x2", geometric_ladder ~scales:(Stdlib.List.init 10 (fun i -> int_of_float (4.0 ** float_of_int i))) ~mult:2);
    ] ;

  Printf.printf
    "\n  -- (J) IS Phi = sum base^(c_i/S0) Lyapunov (non-increasing per tick)? --\n" ;
  let run_phi_lyapunov ~base (stakes : int list) =
    let s0_int = List.fold_left ( + ) 0 stakes in
    let s0f = float_of_int s0_int in
    let st0 =
      List.mapi (fun i s -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero) stakes
    in
    let cfg = SM.make_config ~order:SM.default_int_order ~r:(Z.of_int s0_int) () in
    let phi (st : SM.state) =
      List.fold_left (fun a (ds : SM.delegate_state) -> a +. (base ** (Z.to_float ds.d_credit /. s0f))) 0.0 st
    in
    let max_dphi = ref neg_infinity and sup_phi = ref neg_infinity in
    let st = ref st0 in
    let prev = ref (phi st0) in
    sup_phi := !prev ;
    for _ = 1 to s0_int do
      (match SM.tick cfg !st with None -> () | Some (_w, st') -> st := st') ;
      let p = phi !st in
      let d = p -. !prev in
      if d > !max_dphi then max_dphi := d ;
      if p > !sup_phi then sup_phi := p ;
      prev := p
    done ;
    (!max_dphi, !sup_phi)
  in
  List.iter
    (fun base ->
      Printf.printf "  base=%.1f:\n" base ;
      List.iter
        (fun (label, stakes) ->
          let mdp, sp = run_phi_lyapunov ~base stakes in
          let d = List.length stakes in
          Printf.printf
            "    %-30s D=%-4d  max_dPhi=%+.4f %s  supPhi=%.3f (D=%d)\n"
            label d mdp
            (if mdp <= 1e-6 then "LYAPUNOV-OK" else "*** RISES ***")
            sp d)
        [
          ("(1..100000)x5", geometric_ladder ~scales:[1;10;100;1000;10000;100000] ~mult:5);
          ("7scales x2", geometric_ladder ~scales:(Stdlib.List.init 7 (fun i -> int_of_float (10.0 ** float_of_int i))) ~mult:2);
          ("base4 8scales x2", geometric_ladder ~scales:(Stdlib.List.init 8 (fun i -> int_of_float (4.0 ** float_of_int i))) ~mult:2);
          ("many tinies 4x60+600", (Stdlib.List.init 4 (fun _ -> 60) @ Stdlib.List.init 600 (fun _ -> 1)));
          ("30 equal", Stdlib.List.init 30 (fun _ -> 1));
          ("powers 3^0..8", powers ~base:3.0 ~n:9);
        ])
    [2.0; 2.718281828; 4.0] ;

  Printf.printf
    "\n  -- (K) IS Phi = sum e^(c_i/S0) <= e^H(D) an INDUCTIVE invariant? --\n" ;
  Printf.printf
    "     (boundary test: any tick with Phi_pre <= e^H(D) but Phi_post > e^H(D)?\n\
    \      also: max Phi_pre over RISING ticks vs e^H(D); self-correction check)\n" ;
  let run_phi_invariant (stakes : int list) =
    let s0_int = List.fold_left ( + ) 0 stakes in
    let s0f = float_of_int s0_int in
    let d = List.length stakes in
    let ehd = exp (harmonic_number d) in
    let st0 =
      List.mapi (fun i s -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero) stakes
    in
    let cfg = SM.make_config ~order:SM.default_int_order ~r:(Z.of_int s0_int) () in
    let phi (st : SM.state) =
      List.fold_left (fun a (ds : SM.delegate_state) -> a +. exp (Z.to_float ds.d_credit /. s0f)) 0.0 st
    in
    let sup_phi = ref (phi st0) in
    let crossings = ref 0 in
    let max_pre_rising = ref neg_infinity in
    let st = ref st0 in
    let prev = ref (phi st0) in
    for _ = 1 to s0_int do
      (match SM.tick cfg !st with None -> () | Some (_w, st') -> st := st') ;
      let p = phi !st in
      if !prev <= ehd && p > ehd then incr crossings ;
      if p > !prev && !prev > !max_pre_rising then max_pre_rising := !prev ;
      if p > !sup_phi then sup_phi := p ;
      prev := p
    done ;
    (d, ehd, !sup_phi, !crossings, !max_pre_rising)
  in
  List.iter
    (fun (label, stakes) ->
      let d, ehd, sp, cross, mpr = run_phi_invariant stakes in
      Printf.printf
        "    %-30s D=%-4d e^H(D)=%.2f  supPhi=%.2f  cross=%d %s  maxPre(rise)=%.2f\n"
        label d ehd sp cross
        (if cross = 0 then "INV-HOLDS" else "*** CROSSED ***")
        mpr)
    [
      ("(1..100000)x5", geometric_ladder ~scales:[1;10;100;1000;10000;100000] ~mult:5);
      ("7scales x2", geometric_ladder ~scales:(Stdlib.List.init 7 (fun i -> int_of_float (10.0 ** float_of_int i))) ~mult:2);
      ("base4 8scales x2", geometric_ladder ~scales:(Stdlib.List.init 8 (fun i -> int_of_float (4.0 ** float_of_int i))) ~mult:2);
      ("base4 10scales x2", geometric_ladder ~scales:(Stdlib.List.init 10 (fun i -> int_of_float (4.0 ** float_of_int i))) ~mult:2);
      ("many tinies 4x60+600", (Stdlib.List.init 4 (fun _ -> 60) @ Stdlib.List.init 600 (fun _ -> 1)));
      ("many tinies 6x100+1200", (Stdlib.List.init 6 (fun _ -> 100) @ Stdlib.List.init 1200 (fun _ -> 1)));
      ("30 equal", Stdlib.List.init 30 (fun _ -> 1));
      ("100 equal", Stdlib.List.init 100 (fun _ -> 1));
      ("powers 3^0..8", powers ~base:3.0 ~n:9);
    ] ;

  Printf.printf
    "\n  -- (L) stake-weighted Psi = sum (s_i/S0)·e^(c_i/S0): Lyapunov? bounded? --\n" ;
  let run_psi (stakes : int list) =
    let s0_int = List.fold_left ( + ) 0 stakes in
    let s0f = float_of_int s0_int in
    let d = List.length stakes in
    let st0 =
      List.mapi (fun i s -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero) stakes
    in
    let cfg = SM.make_config ~order:SM.default_int_order ~r:(Z.of_int s0_int) () in
    let psi (st : SM.state) =
      List.fold_left
        (fun a (ds : SM.delegate_state) ->
          a +. (Z.to_float ds.d_stake /. s0f) *. exp (Z.to_float ds.d_credit /. s0f))
        0.0 st
    in
    let sup = ref (psi st0) and max_d = ref neg_infinity in
    let st = ref st0 in
    let prev = ref (psi st0) in
    for _ = 1 to s0_int do
      (match SM.tick cfg !st with None -> () | Some (_w, st') -> st := st') ;
      let p = psi !st in
      if p -. !prev > !max_d then max_d := p -. !prev ;
      if p > !sup then sup := p ;
      prev := p
    done ;
    (d, !sup, !max_d)
  in
  List.iter
    (fun (label, stakes) ->
      let d, sp, md = run_psi stakes in
      Printf.printf "    %-30s D=%-4d  supPsi=%.4f  maxdPsi=%+.4f %s\n"
        label d sp md (if md <= 1e-6 then "LYAPUNOV-OK" else "rises"))
    [
      ("(1..100000)x5", geometric_ladder ~scales:[1;10;100;1000;10000;100000] ~mult:5);
      ("7scales x2", geometric_ladder ~scales:(Stdlib.List.init 7 (fun i -> int_of_float (10.0 ** float_of_int i))) ~mult:2);
      ("base4 8scales x2", geometric_ladder ~scales:(Stdlib.List.init 8 (fun i -> int_of_float (4.0 ** float_of_int i))) ~mult:2);
      ("many tinies 4x60+600", (Stdlib.List.init 4 (fun _ -> 60) @ Stdlib.List.init 600 (fun _ -> 1)));
      ("30 equal", Stdlib.List.init 30 (fun _ -> 1));
      ("powers 3^0..8", powers ~base:3.0 ~n:9);
    ] ;

  Printf.printf
    "\n  -- (M) BARRIER / CONTRACTION probe (does a single-tick-preserved J exist?) --\n" ;
  Printf.printf
    "     For each tick compute the per-tick identity dPhi = Psi - (1-1/e)*e^{p_w}\n\
    \     (p_i=(c_i+s_i)/S0, winner w=argmax p_i).  Report:\n\
    \       T_rise = max{Phi_pre : dPhi>0}  (above it Phi is non-increasing),\n\
    \       maxJump = max dPhi,  barrier bound = T_rise+maxJump  vs  e^H(D),\n\
    \       and at the global-sup-Phi state the Lyapunov ratio\n\
    \       r = (sum x_i e^{p_i}) / ((1-1/e) e^{p_w})  (dPhi<=0  iff  r<=1).\n" ;
  let inv_e = 1.0 -. (1.0 /. exp 1.0) in
  let run_barrier (stakes : int list) =
    let s0_int = List.fold_left ( + ) 0 stakes in
    let s0f = float_of_int s0_int in
    let d = List.length stakes in
    let ehd = exp (harmonic_number d) in
    let st0 =
      List.mapi (fun i s -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero) stakes
    in
    let cfg = SM.make_config ~order:SM.default_int_order ~r:(Z.of_int s0_int) () in
    let phi (st : SM.state) =
      List.fold_left (fun a (ds : SM.delegate_state) -> a +. exp (Z.to_float ds.d_credit /. s0f)) 0.0 st
    in
    (* per-state diagnostics from the PRE-tick state *)
    let diag (st : SM.state) =
      let ps =
        List.map
          (fun (ds : SM.delegate_state) ->
            let x = Z.to_float ds.d_stake /. s0f in
            let p = (Z.to_float ds.d_credit +. Z.to_float ds.d_stake) /. s0f in
            (x, p))
          st
      in
      let psi = List.fold_left (fun a (_, p) -> a +. exp p) 0.0 ps in
      let pw = List.fold_left (fun a (_, p) -> Float.max a p) neg_infinity ps in
      let wavg = List.fold_left (fun a (x, p) -> a +. (x *. exp p)) 0.0 ps in
      (psi, pw, wavg)
    in
    let t_rise = ref neg_infinity and max_jump = ref neg_infinity in
    let sup_phi = ref (phi st0) and sup_r_at = ref nan in
    let st = ref st0 in
    for _ = 1 to s0_int do
      let pre = !st in
      let phi_pre = phi pre in
      let psi, pw, wavg = diag pre in
      let dphi = psi -. (inv_e *. exp pw) -. phi_pre in
      let r = wavg /. (inv_e *. exp pw) in
      (match SM.tick cfg pre with None -> () | Some (_w, st') -> st := st') ;
      let phi_post = phi !st in
      if dphi > 0.0 && phi_pre > !t_rise then t_rise := phi_pre ;
      if dphi > !max_jump then max_jump := dphi ;
      if phi_post > !sup_phi then (sup_phi := phi_post ; sup_r_at := r)
    done ;
    (d, ehd, !sup_phi, !t_rise, !max_jump, !t_rise +. !max_jump, !sup_r_at)
  in
  List.iter
    (fun (label, stakes) ->
      let d, ehd, sp, tr, mj, bb, r = run_barrier stakes in
      Printf.printf
        "    %-26s D=%-4d e^H=%.2f supPhi=%.2f  T_rise=%.2f maxJump=%+.2f  T+J=%.2f %s  r@sup=%.3f\n"
        label d ehd sp tr mj bb
        (if bb <= ehd then "barrier<=e^H" else "*** T+J>e^H ***")
        r)
    [
      ("(1..100000)x5", geometric_ladder ~scales:[1;10;100;1000;10000;100000] ~mult:5);
      ("7scales x2", geometric_ladder ~scales:(Stdlib.List.init 7 (fun i -> int_of_float (10.0 ** float_of_int i))) ~mult:2);
      ("base4 8scales x2", geometric_ladder ~scales:(Stdlib.List.init 8 (fun i -> int_of_float (4.0 ** float_of_int i))) ~mult:2);
      ("base4 10scales x2", geometric_ladder ~scales:(Stdlib.List.init 10 (fun i -> int_of_float (4.0 ** float_of_int i))) ~mult:2);
      ("many tinies 4x60+600", (Stdlib.List.init 4 (fun _ -> 60) @ Stdlib.List.init 600 (fun _ -> 1)));
      ("30 equal", Stdlib.List.init 30 (fun _ -> 1));
      ("100 equal", Stdlib.List.init 100 (fun _ -> 1));
      ("powers 3^0..8", powers ~base:3.0 ~n:9);
      ("powers 2^0..13", powers ~base:2.0 ~n:14);
    ] ;

  Printf.printf
    "\n  -- (N) static-potential convex/concave TENSION: can ANY Σg(c_i) reach H(D)? --\n" ;
  Printf.printf
    "     (a) concave g(c)=(c/S0+1)^α (α<1): Lyapunov against the homogeneous\n\
    \         spread?  Σg≤D (Jensen) ⟹ max-bound multiplier = D^(1/α)−1 vs H(D).\n\
    \     (b) rank-weighted Φ=Σ_j (1/j) e^{c_(j)/S0} (top-heavy, breaks symmetry):\n\
    \         Lyapunov?\n" ;
  let run_concave ~alpha (stakes : int list) =
    let s0_int = List.fold_left ( + ) 0 stakes in
    let s0f = float_of_int s0_int in
    let st0 =
      List.mapi (fun i s -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero) stakes
    in
    let cfg = SM.make_config ~order:SM.default_int_order ~r:(Z.of_int s0_int) () in
    let g (st : SM.state) =
      List.fold_left
        (fun a (ds : SM.delegate_state) -> a +. ((Z.to_float ds.d_credit /. s0f) +. 1.0) ** alpha)
        0.0 st
    in
    let sup = ref (g st0) and maxd = ref neg_infinity in
    let st = ref st0 and prev = ref (g st0) in
    for _ = 1 to s0_int do
      (match SM.tick cfg !st with None -> () | Some (_w, st') -> st := st') ;
      let p = g !st in
      if p -. !prev > !maxd then maxd := p -. !prev ;
      if p > !sup then sup := p ;
      prev := p
    done ;
    (!sup, !maxd)
  in
  let run_rankw (stakes : int list) =
    let s0_int = List.fold_left ( + ) 0 stakes in
    let s0f = float_of_int s0_int in
    let st0 =
      List.mapi (fun i s -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero) stakes
    in
    let cfg = SM.make_config ~order:SM.default_int_order ~r:(Z.of_int s0_int) () in
    let phi (st : SM.state) =
      let cs = List.map (fun (ds : SM.delegate_state) -> Z.to_float ds.d_credit /. s0f) st in
      let cs = List.sort (fun a b -> compare b a) cs in
      let acc = ref 0.0 in
      List.iteri (fun k c -> acc := !acc +. (exp c /. float_of_int (k + 1))) cs ;
      !acc
    in
    let sup = ref (phi st0) and maxd = ref neg_infinity in
    let st = ref st0 and prev = ref (phi st0) in
    for _ = 1 to s0_int do
      (match SM.tick cfg !st with None -> () | Some (_w, st') -> st := st') ;
      let p = phi !st in
      if p -. !prev > !maxd then maxd := p -. !prev ;
      if p > !sup then sup := p ;
      prev := p
    done ;
    (!sup, !maxd)
  in
  let fam =
    [
      ("(1..100000)x5", geometric_ladder ~scales:[1;10;100;1000;10000;100000] ~mult:5);
      ("30 equal", Stdlib.List.init 30 (fun _ -> 1));
      ("powers 3^0..8", powers ~base:3.0 ~n:9);
    ]
  in
  List.iter
    (fun alpha ->
      Printf.printf "    (a) α=%.2f:\n" alpha ;
      List.iter
        (fun (label, stakes) ->
          let d = List.length stakes in
          let sup, maxd = run_concave ~alpha stakes in
          let bound_mult = (float_of_int d ** (1.0 /. alpha)) -. 1.0 in
          Printf.printf
            "      %-22s D=%-4d supΣg=%.2f maxdΣg=%+.4f %s  max-bound=%.1f·S0 (H(D)=%.2f)\n"
            label d sup maxd
            (if maxd <= 1e-6 then "LYAPUNOV" else "rises")
            bound_mult (harmonic_number d))
        fam)
    [0.3; 0.5; 0.7; 0.9] ;
  Printf.printf "    (b) rank-weighted top-heavy exp:\n" ;
  List.iter
    (fun (label, stakes) ->
      let d = List.length stakes in
      let sup, maxd = run_rankw stakes in
      Printf.printf "      %-22s D=%-4d supΦ=%.3f maxdΦ=%+.4f %s\n"
        label d sup maxd (if maxd <= 1e-6 then "LYAPUNOV" else "rises"))
    fam ;

  Printf.printf
    "\n  -- (O) PER-RANK lag invariant (route B, integer): λ_(j) <= Σ_{i=j}^D 1/i ? --\n" ;
  Printf.printf
    "     Sort lags (c/S0) descending; candidate per-rank bound\n\
    \       λ_(j) <= H(D) − H(j−1) = Σ_{i=j}^{D} 1/i   (j=1 gives λ_(1) <= H(D) = C2).\n\
    \     Report sup_n λ_(j) vs RHS_j (ratio<1 ⇒ holds), and whether it is a\n\
    \     SINGLE-TICK invariant (any tick with all λ_(j)<=RHS_j pre but some\n\
    \     λ_(j)>RHS_j post ⇒ NOT inductive locally).\n" ;
  let h_tail d j =
    (* Σ_{i=j}^{d} 1/i = H(d) − H(j−1) *)
    let s = ref 0.0 in
    for i = j to d do s := !s +. (1.0 /. float_of_int i) done ;
    !s
  in
  let run_per_rank (stakes : int list) =
    let s0_int = List.fold_left ( + ) 0 stakes in
    let s0f = float_of_int s0_int in
    let d = List.length stakes in
    let st0 =
      List.mapi (fun i s -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero) stakes
    in
    let cfg = SM.make_config ~order:SM.default_int_order ~r:(Z.of_int s0_int) () in
    let sorted_lags (st : SM.state) =
      let cs = List.map (fun (ds : SM.delegate_state) -> Z.to_float ds.d_credit /. s0f) st in
      Array.of_list (List.sort (fun a b -> compare b a) cs)
    in
    let sup = Array.make d neg_infinity in
    let local_violation = ref false in
    let record arr =
      Array.iteri (fun k v -> if v > sup.(k) then sup.(k) <- v) arr
    in
    (* single-tick local check: pre satisfies all ranks, post violates some *)
    let satisfies arr =
      let ok = ref true in
      Array.iteri (fun k v -> if v > h_tail d (k + 1) +. 1e-9 then ok := false) arr ;
      !ok
    in
    let st = ref st0 in
    record (sorted_lags st0) ;
    for _ = 1 to s0_int do
      let pre = sorted_lags !st in
      (match SM.tick cfg !st with None -> () | Some (_w, st') -> st := st') ;
      let post = sorted_lags !st in
      if satisfies pre && not (satisfies post) then local_violation := true ;
      record post
    done ;
    (d, sup, !local_violation)
  in
  let worst_rank_ratio = ref 0.0 in
  List.iter
    (fun (label, stakes) ->
      let d, sup, locv = run_per_rank stakes in
      Printf.printf "    %-26s D=%-4d  " label d ;
      let any_break = ref false in
      let jmax = min d 6 in
      for j = 1 to jmax do
        let rhs = h_tail d j in
        let r = sup.(j - 1) /. rhs in
        if r > !worst_rank_ratio then worst_rank_ratio := r ;
        if r >= 1.0 then any_break := true ;
        Printf.printf "λ(%d)=%.2f/%.2f=%.2f " j sup.(j - 1) rhs r
      done ;
      Printf.printf " %s %s\n"
        (if !any_break then "*** RANK-BOUND BREAK ***" else "rank-ok")
        (if locv then "(NOT single-tick-local)" else "(single-tick-local✓)"))
    [
      ("(1..100000)x5", geometric_ladder ~scales:[1;10;100;1000;10000;100000] ~mult:5);
      ("7scales x2", geometric_ladder ~scales:(Stdlib.List.init 7 (fun i -> int_of_float (10.0 ** float_of_int i))) ~mult:2);
      ("base4 10scales x2", geometric_ladder ~scales:(Stdlib.List.init 10 (fun i -> int_of_float (4.0 ** float_of_int i))) ~mult:2);
      ("powers 3^0..8", powers ~base:3.0 ~n:9);
      ("30 equal", Stdlib.List.init 30 (fun _ -> 1));
      ("100 equal", Stdlib.List.init 100 (fun _ -> 1));
      ("many tinies 4x60+600", (Stdlib.List.init 4 (fun _ -> 60) @ Stdlib.List.init 600 (fun _ -> 1)));
    ] ;
  Printf.printf "    WORST per-rank ratio = %.4f (>=1 refutes the per-rank invariant)\n" !worst_rank_ratio ;

  Printf.printf
    "\n  -- (P) ADVERSARIAL single-tick-locality of the per-rank bound (DECISIVE) --\n" ;
  Printf.printf
    "     Construct ARBITRARY type-valid saturating states (Σc=0, c>−S0, per-rank\n\
    \     λ_(j)<=RHS_j, biased to the boundary, with whale stakes + random\n\
    \     stake↔lag pairing), apply ONE SwrrModel.tick, check post per-rank.\n\
    \     ANY post-violation ⇒ the per-rank bound is NOT single-tick-local (only\n\
    \     reachability) — same status as Φ.  Zero violations over many trials ⇒\n\
    \     strong evidence it IS inductive ⇒ provable by induction.\n" ;
  let h_tail_d d j =
    let s = ref 0.0 in
    for i = j to d do s := !s +. (1.0 /. float_of_int i) done ;
    !s
  in
  let run_adv ~cap ~label =
    Random.init 20260608 ;
    let trials = 300000 in
    let violations = ref 0 and worst_post = ref 0.0 and worst_witness = ref "" in
    let feasible_skipped = ref 0 in
    for _t = 1 to trials do
      let d = 3 + Random.int 8 in
      (* stakes: small random, with a chance of one/two whales (big x_i).
         [cap] = enforce max_stake_third (3·max <= S0) by regenerating. *)
      let stakes = ref [||] in
      let ok = ref false and guard = ref 0 in
      while not !ok && !guard < 50 do
        incr guard ;
        let s =
          Array.init d (fun _ ->
            let base = 1 + Random.int 40 in
            if Random.int 4 = 0 then base * (1 + Random.int 30) else base)
        in
        let s0 = Array.fold_left ( + ) 0 s in
        let mx = Array.fold_left max 0 s in
        if (not cap) || 3 * mx <= s0 then (stakes := s ; ok := true)
      done ;
      if not !ok then incr feasible_skipped
      else begin
        let stakes = !stakes in
        let s0 = Array.fold_left ( + ) 0 stakes in
        let s0f = float_of_int s0 in
        let rhs = Array.init d (fun j -> h_tail_d d (j + 1)) in
        (* GUARANTEED-FEASIBLE: baseline λ_(j)=RHS_j−1 (Σ=0, sorted, >−1), then
           random conservative transfers raise a top rank toward RHS_j and lower
           a bottom rank toward −1 — preserving Σ=0, sort, and bounds. *)
        let lags = Array.init d (fun j -> rhs.(j) -. 1.0) in
        let ntr = 6 + Random.int 16 in
        for _ = 1 to ntr do
          let hi = Random.int (max 1 (min 3 (d / 2))) in
          let lo = d - 1 - Random.int (max 1 (d / 2)) in
          if hi < lo then begin
            let room_up = rhs.(hi) -. lags.(hi) in
            let room_dn = lags.(lo) -. (-1.0) in
            let sort_up = if hi > 0 then lags.(hi - 1) -. lags.(hi) else infinity in
            let sort_dn = if lo < d - 1 then lags.(lo) -. lags.(lo + 1) else infinity in
            let cp = Float.min (Float.min room_up sort_up) (Float.min room_dn sort_dn) in
            let delta = (if cp > 0.0 then cp else 0.0) *. Random.float 1.0 in
            lags.(hi) <- lags.(hi) +. delta ;
            lags.(lo) <- lags.(lo) -. delta
          end
        done ;
        let perm = Array.init d (fun i -> i) in
        for i = d - 1 downto 1 do
          let k = Random.int (i + 1) in
          let tmp = perm.(i) in perm.(i) <- perm.(k) ; perm.(k) <- tmp
        done ;
        let credit = Array.make d 0 in
        Array.iteri (fun j lam -> credit.(perm.(j)) <- int_of_float (Float.round (lam *. s0f))) lags ;
        let res = Array.fold_left ( + ) 0 credit in
        credit.(0) <- credit.(0) - res ;
        let st =
          Array.to_list
            (Array.mapi
               (fun i _ ->
                 SM.mk_delegate_state ~id:i ~stake:(Z.of_int stakes.(i)) ~credit:(Z.of_int credit.(i)))
               stakes)
        in
        let pre_lags =
          List.map (fun (ds : SM.delegate_state) -> Z.to_float ds.d_credit /. s0f) st
          |> List.sort (fun a b -> compare b a) |> Array.of_list
        in
        let pre_ok = ref true in
        Array.iteri (fun j v -> if v > rhs.(j) +. 1e-9 then pre_ok := false) pre_lags ;
        let pre_lb = List.for_all (fun (ds : SM.delegate_state) -> Z.to_float ds.d_credit /. s0f > -1.0) st in
        if not (!pre_ok && pre_lb) then incr feasible_skipped
        else begin
          let cfg = SM.make_config ~order:SM.default_int_order ~r:(Z.of_int s0) () in
          match SM.tick cfg st with
          | None -> ()
          | Some (_w, st') ->
            let post =
              List.map (fun (ds : SM.delegate_state) -> Z.to_float ds.d_credit /. s0f) st'
              |> List.sort (fun a b -> compare b a) |> Array.of_list
            in
            Array.iteri
              (fun j v ->
                let r = v /. rhs.(j) in
                if r > !worst_post then begin
                  worst_post := r ;
                  worst_witness :=
                    Printf.sprintf "D=%d j=%d post-λ=%.4f RHS=%.4f  PRE (stake,credit; S0=%d)=[%s]"
                      d (j + 1) v rhs.(j) s0
                      (String.concat "; "
                         (List.map
                            (fun (ds : SM.delegate_state) ->
                              Printf.sprintf "(%s,%s)" (Z.to_string ds.d_stake) (Z.to_string ds.d_credit))
                            st))
                end ;
                if v > rhs.(j) +. 1e-6 then incr violations)
              post
        end
      end
    done ;
    Printf.printf
      "    [%s] trials=%d  skipped=%d  POST-VIOLATIONS=%d  worst post λ/RHS=%.4f\n"
      label trials !feasible_skipped !violations !worst_post ;
    if !violations = 0 then
      Printf.printf "       ⇒ NO single-tick-local violation (strong evidence INDUCTIVE)\n"
    else
      Printf.printf "       *** %d VIOLATIONS — reachability-only, NOT local. witness:\n       %s\n"
        !violations !worst_witness
  in
  run_adv ~cap:false ~label:"UNCAPPED (C2 unconditional)" ;
  run_adv ~cap:true ~label:"max_stake_third (3·max<=S0)" ;
  (* targeted: whale tuned to x ≈ 1/3 (AT the cap) placed at a saturated mid-rank,
     with the ranks above it set just high enough that it is NOT selected — the
     exact cluster/leapfrog mechanism that broke the uncapped bound. *)
  Random.init 31337 ;
  let tviol = ref 0 and tworst = ref 0.0 and twit = ref "" and tskip = ref 0 in
  for _ = 1 to 2000000 do
    let d = 6 + Random.int 7 in
    let others = Array.init (d - 1) (fun _ -> 1 + Random.int 60) in
    let so = Array.fold_left ( + ) 0 others in
    let whale = max 1 ((so / 2) - Random.int 4) in (* x = whale/(whale+so) ≈ 1/3 *)
    let s0 = whale + so in
    if 3 * whale > s0 then incr tskip
    else begin
      let s0f = float_of_int s0 in
      let rhs = Array.init d (fun j -> h_tail_d d (j + 1)) in
      let rr = 4 + Random.int 3 in (* whale at 1-based rank rr ∈ {4,5,6} *)
      if rr > d then incr tskip
      else begin
        (* sorted lags: ranks 1..rr−1 just below their RHS (and > whale post); whale
           at rank rr ≈ RHS_rr; ranks rr+1..D equal value v to force Σ=0. *)
        let lags = Array.make d 0.0 in
        for j = 0 to rr - 2 do lags.(j) <- rhs.(j) -. 0.01 -. Random.float 0.05 done ;
        lags.(rr - 1) <- rhs.(rr - 1) -. 0.005 -. Random.float 0.02 ;
        let top_sum = ref 0.0 in
        for j = 0 to rr - 1 do top_sum := !top_sum +. lags.(j) done ;
        let v = -. !top_sum /. float_of_int (d - rr) in
        if v <= -1.0 +. 1e-6 || v > lags.(rr - 1) +. 1e-9 then incr tskip
        else begin
          for j = rr to d - 1 do lags.(j) <- v done ;
          (* whale (index 0) gets the rank-rr lag; others get the rest in order *)
          let credit = Array.make d 0 in
          credit.(0) <- int_of_float (Float.round (lags.(rr - 1) *. s0f)) ;
          let oi = ref 0 in
          let assign j =
            credit.(1 + !oi) <- int_of_float (Float.round (lags.(j) *. s0f)) ; incr oi
          in
          for j = 0 to rr - 2 do assign j done ;
          for j = rr to d - 1 do assign j done ;
          let res = Array.fold_left ( + ) 0 credit in
          credit.(1) <- credit.(1) - res ;
          let stakes = Array.append [| whale |] others in
          let st =
            Array.to_list
              (Array.mapi
                 (fun i _ -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int stakes.(i)) ~credit:(Z.of_int credit.(i)))
                 stakes)
          in
          let pre =
            List.map (fun (ds : SM.delegate_state) -> Z.to_float ds.d_credit /. s0f) st
            |> List.sort (fun a b -> compare b a) |> Array.of_list
          in
          let pre_ok = ref true in
          Array.iteri (fun j x -> if x > rhs.(j) +. 1e-9 || x <= -1.0 +. 1e-12 then pre_ok := false) pre ;
          if not !pre_ok then incr tskip
          else begin
            let cfg = SM.make_config ~order:SM.default_int_order ~r:(Z.of_int s0) () in
            match SM.tick cfg st with
            | None -> ()
            | Some (_w, st') ->
              let post =
                List.map (fun (ds : SM.delegate_state) -> Z.to_float ds.d_credit /. s0f) st'
                |> List.sort (fun a b -> compare b a) |> Array.of_list
              in
              Array.iteri
                (fun j x ->
                  let ratio = x /. rhs.(j) in
                  if ratio > !tworst then begin
                    tworst := ratio ;
                    twit := Printf.sprintf "D=%d rank=%d post-λ=%.4f RHS=%.4f x_whale=%.3f" d (j + 1) x rhs.(j) (float_of_int whale /. s0f)
                  end ;
                  if x > rhs.(j) +. 1e-6 then incr tviol)
                post
          end
        end
      end
    end
  done ;
  Printf.printf "    [TARGETED near-cap whale @ mid-rank, capped] skipped=%d  POST-VIOLATIONS=%d  worst=%.4f\n"
    !tskip !tviol !tworst ;
  Printf.printf "       %s  %s\n"
    (if !tviol = 0 then "⇒ no crossing even when targeted ⇒ capped per-rank plausibly INDUCTIVE" else "*** CAPPED VIOLATION — conditional route also dead")
    !twit ;

  Printf.printf
    "\n  -- (Q) ORBIT CHARGING structure at the peak-lag state (trajectory route) --\n" ;
  Printf.printf
    "     Find the tick T where some delegate m reaches the global max lag.  Look\n\
    \     back to m's previous win (t0); during the starvation window (t0,T] every\n\
    \     winner w had credit >= c_m(t) (greedy).  Print the winners' COUNT\n\
    \     multiset (sorted desc) and the 'charging sum' Σ_k 1/k over distinct\n\
    \     blockers — does the harmonic Σ1/k emerge?  (peak lag should be ~ Σ.)\n" ;
  let run_charging (stakes : int list) =
    let s0_int = List.fold_left ( + ) 0 stakes in
    let s0f = float_of_int s0_int in
    let d = List.length stakes in
    let st0 =
      List.mapi (fun i s -> SM.mk_delegate_state ~id:i ~stake:(Z.of_int s) ~credit:Z.zero) stakes
    in
    let cfg = SM.make_config ~order:SM.default_int_order ~r:(Z.of_int s0_int) () in
    (* record full trajectory: state and winner at each tick *)
    let states = Array.make (s0_int + 1) st0 in
    let winners = Array.make s0_int (-1) in
    let st = ref st0 in
    for n = 0 to s0_int - 1 do
      (match SM.tick cfg !st with
       | None -> ()
       | Some (w, st') -> winners.(n) <- w ; st := st' ; states.(n + 1) <- st') ;
    done ;
    (* peak-lag delegate m and time T *)
    let best = ref neg_infinity and bm = ref (-1) and bT = ref 0 in
    Array.iteri
      (fun n (st : SM.state) ->
        List.iter
          (fun (ds : SM.delegate_state) ->
            let lam = Z.to_float ds.d_credit /. s0f in
            if lam > !best then (best := lam ; bm := ds.d_id ; bT := n))
          st)
      states ;
    (* m's previous win before T *)
    let t0 = ref (-1) in
    for n = 0 to !bT - 1 do if winners.(n) = !bm then t0 := n done ;
    let lo = !t0 + 1 in
    (* winner-count multiset over (t0, T] *)
    let cnt = Hashtbl.create 16 in
    for n = lo to !bT - 1 do
      let w = winners.(n) in
      if w >= 0 then Hashtbl.replace cnt w (1 + (try Hashtbl.find cnt w with Not_found -> 0))
    done ;
    let counts = Hashtbl.fold (fun _ c acc -> c :: acc) cnt [] |> List.sort (fun a b -> compare b a) in
    let nblock = List.length counts in
    let charging = ref 0.0 in
    for k = 1 to nblock do charging := !charging +. (1.0 /. float_of_int k) done ;
    (d, !best, !bm, !bT - lo + 1, counts, nblock, !charging)
  in
  List.iter
    (fun (label, stakes) ->
      let d, peak, m, win, counts, nb, charg = run_charging stakes in
      Printf.printf
        "    %-24s D=%-4d peak-lag=%.3f (H=%.2f) m=%d window=%d distinct-blockers=%d H(blk)=%.3f\n"
        label d peak (harmonic_number d) m win nb charg ;
      Printf.printf "      blocker win-counts (desc): [%s]\n"
        (String.concat ";" (List.map string_of_int (List.filteri (fun i _ -> i < 16) counts))))
    [
      ("(1..100000)x5", geometric_ladder ~scales:[1;10;100;1000;10000;100000] ~mult:5);
      ("7scales x2", geometric_ladder ~scales:(Stdlib.List.init 7 (fun i -> int_of_float (10.0 ** float_of_int i))) ~mult:2);
      ("base4 10scales x2", geometric_ladder ~scales:(Stdlib.List.init 10 (fun i -> int_of_float (4.0 ** float_of_int i))) ~mult:2);
      ("powers 3^0..8", powers ~base:3.0 ~n:9);
      ("30 equal", Stdlib.List.init 30 (fun _ -> 1));
    ] ;

  Printf.printf
    "\n  -- (R) does peak lag track #SCALES (k) rather than D?  (brainstorm: no-whale) --\n" ;
  Printf.printf
    "     If lag ~ H(k) with k = #distinct stake scales (NOT H(D)), then bounding\n\
    \     the stake spread (few scales / bounded ratio) gives a SMALL constant\n\
    \     bound — a tractable conditional C2.  Vary #scales and multiplicity\n\
    \     (D = k·mult) and the geometric base (ratio); read lag/H(k) vs lag/H(D).\n" ;
  List.iter
    (fun (base, k, mult) ->
      let scales = Stdlib.List.init k (fun i -> int_of_float (base ** float_of_int i)) in
      let stakes = geometric_ladder ~scales ~mult in
      let d = List.length stakes in
      let sup = run_sup_def stakes in
      Printf.printf
        "    base=%-5.1f k=%-2d mult=%-3d  D=%-4d  peak=%.3f  H(k)=%.2f H(D)=%.2f  peak/H(k)=%.2f peak/H(D)=%.2f\n"
        base k mult d sup (harmonic_number k) (harmonic_number d)
        (sup /. harmonic_number k) (sup /. harmonic_number d))
    [
      (* fix k, grow mult (D grows, scales fixed): does peak stay ~constant? *)
      (10.0, 4, 1); (10.0, 4, 5); (10.0, 4, 20); (10.0, 4, 50);
      (* fix mult, grow k (D grows WITH scales): does peak grow with k? *)
      (10.0, 2, 5); (10.0, 3, 5); (10.0, 4, 5); (10.0, 5, 5); (10.0, 6, 5); (10.0, 7, 5);
      (* vary base (stake ratio) at fixed k=4 *)
      (2.0, 4, 5); (4.0, 4, 5); (10.0, 4, 5); (100.0, 4, 5);
    ] ;

  Printf.printf "\n  ============================================================\n" ;
  Printf.printf "  WORST ratio sup_def/H(D) = %.4f  at  %s\n" (fst !best_ratio) (snd !best_ratio) ;
  Printf.printf
    "  READ: ratio < 1 across all rows ⟹ strong evidence c < H(D)·S0 holds\n\
    \  unconditionally; the closer to 1, the tighter the constant.  Any ratio\n\
    \  >= 1 is a refutation witness — capture and stop.\n%!"
