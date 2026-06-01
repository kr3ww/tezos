(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(* SwrrMtf.v — move-to-front (proto-faithful, DYNAMIC tie-break) semantics
   and the phantom-invariant route to the credit upper bound (cont. 85).

   Motivation (see notes/DYNAMICAL_ATTACK.md cont. 84/85).  The base spec
   [SwrrSpec.v] models the tie-break as an ABSTRACT STATIC order, so the
   credit bound must hold for EVERY order, forcing the loose [2·S0] ceiling
   and admitting adversarial counterexamples.  The proto's ACTUAL tie-break
   is move-to-front (among equal [c+s] the earliest in the credit list wins;
   the winner is consed to the front).  This is DYNAMIC — no static order can
   express it — and empirically much tighter than the abstract 2·S0 (proto
   probe: ceiling ~1.46·S0, ZERO delegates ever at [c+s >= 2·S0]; the older
   "1.23·S0" was an under-explored D<=8 figure, corrected cont. 92 — see
   notes/P_CHARACTERIZATION.md §5.3).  This theory models it and aims to
   discharge [at_most_one_near2S0] from a move-to-front structural invariant
   (the "phantom" P of SwrrSpec.v's reduction frame). *)

From SwrrSpec Require Import SwrrSpec.
From Stdlib Require Import List ZArith Lia Permutation.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   § A — Minimum-stake realism (kept per design discussion; INERT for the
   credit bound by scale-invariance, but true on mainnet and recorded).

   [min_stake_bound s_min st] : every delegate stakes at least [s_min].
   It yields [S0 >= D · s_min] (D = number of delegates).  NB this does NOT
   help the credit bound: the SWRR dynamics depend only on the weight vector
   [s_d / S0] and credits scale linearly with S0, so any counterexample with
   tiny stakes rescales to one with all stakes >= s_min (verified by Compute:
   [1,1,3,3,3] and [100,100,300,300,300] produce identical winner sequences).
   ========================================================================= *)

Definition min_stake_bound (s_min : Z) (st : state) : Prop :=
  Forall (fun d => s_min <= d_stake d) st.

Lemma min_stake_total : forall s_min st,
  min_stake_bound s_min st ->
  Z.of_nat (length st) * s_min <= total_stake st.
Proof.
  intros s_min st H. rewrite total_stake_as_fold_right.
  induction st as [|d r IH]; [cbn; lia|].
  inversion H as [|x l Hd Hr Heq]; subst.
  cbn [length fold_right]. rewrite Nat2Z.inj_succ.
  specialize (IH Hr). nia.
Qed.

(* =========================================================================
   § B — Move-to-front operational semantics.

   The credit DYNAMICS are identical to [SwrrSpec.tick] (increment c += s for
   all; winner's credit -= S0); only (1) the tie-break is "earliest in list
   among credit-maximisers" (no abstract order), and (2) the winner is moved
   to the FRONT of the list after the deduction.  So [tick_mtf st] is a
   PERMUTATION of the record multiset a static tick would produce.
   ========================================================================= *)

(* Earliest credit-maximiser of a list (switches only on STRICTLY greater
   credit, so the first maximiser is kept — that is the list-position
   tie-break). *)
Definition mtf_pick (st : state) : option delegate :=
  match st with
  | [] => None
  | d :: rest =>
      Some (d_id (fold_left
        (fun cur d' => if Z.gtb (d_credit d') (d_credit cur) then d' else cur)
        rest d))
  end.

(* Deduct [s0] from the winner's credit (leaves list order unchanged). *)
Definition deduct_winner (w : delegate) (s0 : Z) (st : state) : state :=
  map (fun d => if Nat.eqb (d_id d) w
                then mkDelegateState (d_id d) (d_stake d) (d_credit d - s0)
                else d) st.

(* Move the (unique, by NoDup) delegate [w] to the front of the list. *)
Definition move_to_front (w : delegate) (st : state) : state :=
  filter (fun d => Nat.eqb (d_id d) w) st
  ++ filter (fun d => negb (Nat.eqb (d_id d) w)) st.

Definition tick_mtf (st : state) : option (delegate * state) :=
  let ci := credit_increment st in
  match mtf_pick ci with
  | None => None
  | Some w => Some (w, move_to_front w (deduct_winner w (total_stake ci) ci))
  end.

(* =========================================================================
   § C — Sanity: tick_mtf on the cap-respecting clean entry [1,1,3,3,3].
   Expected: increment gives credits = stakes [1,1,3,3,3]; earliest max is
   id 2 (credit 3); s0 = 11; winner id 2 -> credit 3 - 11 = -8, moved to
   front; the losers keep their incremented credit (c + s).
   ========================================================================= *)

Definition stA : state :=
  [mkDelegateState 0%nat 1 0; mkDelegateState 1%nat 1 0; mkDelegateState 2%nat 3 0;
   mkDelegateState 3%nat 3 0; mkDelegateState 4%nat 3 0].

Compute (tick_mtf stA).

(* =========================================================================
   § D — Phantom-invariant hunt: the credit-SORTED candidate is FALSE.

   The natural move-to-front phantom would be "the credit list stays sorted
   ascending" (recent winners — low credit after their -S0 drop — at the
   front).  It holds for several ticks but FAILS: along the [1,1,3,3,3]
   trajectory the list order is the RECENCY order (last winner consed to
   front), which is NOT the credit order.  At step 6 the front delegate
   carries credit -4 while a later delegate carries -5, so the list is not
   credit-ascending (and the front is not even the minimum).

   Consequence: the move-to-front phantom that would discharge
   [at_most_one_near2S0] is NOT the simple credit-sorted invariant; it must
   encode the weaker recency/credit relationship (akin to the M-drift bound).
   Identifying it is the open crux of the move-to-front route.  Recorded as a
   machine-checked negative witness so the dead candidate is not re-walked.
   ========================================================================= *)

Fixpoint run_mtf (n : nat) (st : state) : state :=
  match n with
  | O => st
  | S k => match tick_mtf st with Some (_, st') => run_mtf k st' | None => st end
  end.

Definition creds_in_list_order (st : state) : list Z := map d_credit st.

(* The credit list is NOT sorted ascending at step 6: the recency-ordered
   front (-4) exceeds a later entry (-5). *)
Example mtf_list_not_credit_sorted :
  creds_in_list_order (run_mtf 6 stA) = [-4; -5; -5; 7; 7].
Proof. vm_compute. reflexivity. Qed.

(* The orbit is S0-periodic under move-to-front too (consistent with the
   abstract [orbit_periodic_at_total_stake]): all credits return to 0. *)
Example mtf_orbit_periodic_stA :
  creds_in_list_order (run_mtf 11 stA) = [0; 0; 0; 0; 0].
Proof. vm_compute. reflexivity. Qed.

(* =========================================================================
   § E — tick_mtf instantiates the transition-parametric closure (cont. 88).

   The proto's REAL tie-break (move-to-front) instantiates the SAME modular
   credit-upper-bound closure as the abstract-order [tick]
   ([SwrrSpec.credit_upper_bound_via_transition]).  We parametrise on the
   TRANSITION, not on a static order — [tick_mtf] is dynamic and cannot
   instantiate any static [order].  The credit dynamics are identical across
   tie-breaks, so the per-step preservation transfers; the only MTF-specific
   work is showing [tick_mtf]'s output is a PERMUTATION of the same per-tick
   credit map (move-to-front only reorders), which preserves wf, the cap,
   total_stake, the state correspondence, and the winner-is-argmax property.
   Verified by Compute on the real [tick_mtf] before this refactor (winner =
   argmax c+s, recurrence M'=max(P¹−S0,P²); notes/P_CHARACTERIZATION.md §6).

   This CONCRETISES the bound to the proto rule (empirical ceiling ~1.46·S0,
   cont. 92; was mis-stated 1.23) and
   shares all modular infrastructure; it does NOT lower the discharge
   difficulty for D≥6 (the open obligation is the same trajectory wall —
   §7.1/§7.2): a sufficient + discharged [P_inv] for [reachable_via tick_mtf].
   ========================================================================= *)
(* The fold function inside mtf_pick (acc=cur, elem=d'). *)
Definition mtf_f (cur d' : delegate_state) : delegate_state :=
  if Z.gtb (d_credit d') (d_credit cur) then d' else cur.

Lemma mtf_f_credit : forall cur d',
  d_credit (mtf_f cur d') = Z.max (d_credit cur) (d_credit d').
Proof.
  intros cur d'. unfold mtf_f.
  destruct (Z.gtb_spec (d_credit d') (d_credit cur)) as [Hgt|Hle].
  - rewrite Z.max_r by lia. reflexivity.
  - rewrite Z.max_l by lia. reflexivity.
Qed.

Lemma mtf_f_cases : forall a b, mtf_f a b = a \/ mtf_f a b = b.
Proof.
  intros a b. unfold mtf_f.
  destruct (Z.gtb (d_credit b) (d_credit a)); [right|left]; reflexivity.
Qed.

(* fold result is a member of (seed :: rest). *)
Lemma mtf_fold_in : forall rest d, In (fold_left mtf_f rest d) (d :: rest).
Proof.
  induction rest as [|x r IH]; intro d.
  - left; reflexivity.
  - change (fold_left mtf_f (x :: r) d) with (fold_left mtf_f r (mtf_f d x)).
    destruct (IH (mtf_f d x)) as [Heq | Hin].
    + rewrite <- Heq. destruct (mtf_f_cases d x) as [Hc | Hc]; rewrite Hc.
      * left; reflexivity.
      * right; left; reflexivity.
    + right; right; exact Hin.
Qed.

(* fold result dominates every element in credit. *)
Lemma mtf_fold_ge : forall rest d e,
  In e (d :: rest) -> d_credit e <= d_credit (fold_left mtf_f rest d).
Proof.
  induction rest as [|x r IH]; intros d e Hin.
  - destruct Hin as [Heq | []]. subst e. change (fold_left mtf_f [] d) with d. lia.
  - change (fold_left mtf_f (x :: r) d) with (fold_left mtf_f r (mtf_f d x)).
    assert (Hged : d_credit d <= d_credit (mtf_f d x))
      by (rewrite mtf_f_credit; apply Z.le_max_l).
    assert (Hgex : d_credit x <= d_credit (mtf_f d x))
      by (rewrite mtf_f_credit; apply Z.le_max_r).
    destruct Hin as [Heq | [Heq | Hin]].
    + subst e. eapply Z.le_trans; [exact Hged | apply (IH (mtf_f d x)); left; reflexivity].
    + subst e. eapply Z.le_trans; [exact Hgex | apply (IH (mtf_f d x)); left; reflexivity].
    + apply (IH (mtf_f d x)). right; exact Hin.
Qed.

(* mtf_pick selects a credit-maximiser. *)
Lemma mtf_pick_max : forall st w,
  mtf_pick st = Some w ->
  exists d_w, In d_w st /\ d_id d_w = w
              /\ forall e, In e st -> d_credit e <= d_credit d_w.
Proof.
  intros [|d rest] w Hpw; [discriminate|].
  cbn in Hpw. injection Hpw as <-.
  exists (fold_left mtf_f rest d).
  split; [apply mtf_fold_in|]. split; [reflexivity|].
  intros e Hin. apply mtf_fold_ge. exact Hin.
Qed.

(* move_to_front is a permutation of its argument. *)
Lemma move_to_front_perm : forall w st, Permutation (move_to_front w st) st.
Proof.
  intros w st. unfold move_to_front.
  induction st as [|d r IH]; [reflexivity|].
  change (filter (fun d => Nat.eqb (d_id d) w) (d :: r))
    with (if Nat.eqb (d_id d) w
          then d :: filter (fun d => Nat.eqb (d_id d) w) r
          else filter (fun d => Nat.eqb (d_id d) w) r).
  change (filter (fun d => negb (Nat.eqb (d_id d) w)) (d :: r))
    with (if negb (Nat.eqb (d_id d) w)
          then d :: filter (fun d => negb (Nat.eqb (d_id d) w)) r
          else filter (fun d => negb (Nat.eqb (d_id d) w)) r).
  destruct (Nat.eqb (d_id d) w) eqn:E; cbn [negb].
  - apply perm_skip. exact IH.
  - apply Permutation_trans with
      (d :: (filter (fun d => Nat.eqb (d_id d) w) r
             ++ filter (fun d => negb (Nat.eqb (d_id d) w)) r)).
    + symmetry. apply Permutation_middle.
    + apply perm_skip. exact IH.
Qed.

(* total_stake is permutation-invariant. *)
Lemma total_stake_perm : forall l l', Permutation l l' -> total_stake l = total_stake l'.
Proof.
  intros l l' Hp. rewrite !total_stake_as_fold_right.
  induction Hp; cbn; lia.
Qed.

(* deduct_winner credit map + identities. *)
Lemma deduct_winner_in : forall w s0 ci d',
  In d' (deduct_winner w s0 ci) ->
  exists dc, In dc ci /\ d_id d' = d_id dc /\ d_stake d' = d_stake dc
             /\ d_credit d' = d_credit dc - (if Nat.eqb (d_id dc) w then s0 else 0).
Proof.
  intros w s0 ci d' Hin. unfold deduct_winner in Hin.
  apply in_map_iff in Hin. destruct Hin as [dc [Heq Hin]].
  exists dc. split; [exact Hin|].
  destruct (Nat.eqb (d_id dc) w) eqn:E; subst d';
    cbn [d_id d_stake d_credit]; repeat split; lia.
Qed.

(* deduct_winner preserves the id list and the stakes. *)
Lemma deduct_winner_ids : forall w s0 l, map d_id (deduct_winner w s0 l) = map d_id l.
Proof.
  intros w s0 l. unfold deduct_winner. rewrite map_map. apply map_ext.
  intro d. destruct (Nat.eqb (d_id d) w); reflexivity.
Qed.

Lemma total_stake_map_eq : forall (f : delegate_state -> delegate_state) l,
  (forall d, d_stake (f d) = d_stake d) -> total_stake (map f l) = total_stake l.
Proof.
  intros f l Hf. rewrite !total_stake_as_fold_right.
  induction l as [|d r IH]; [reflexivity|].
  change (map f (d :: r)) with (f d :: map f r).
  change (fold_right (fun d acc => d_stake d + acc) 0 (f d :: map f r))
    with (d_stake (f d) + fold_right (fun d acc => d_stake d + acc) 0 (map f r)).
  change (fold_right (fun d acc => d_stake d + acc) 0 (d :: r))
    with (d_stake d + fold_right (fun d acc => d_stake d + acc) 0 r).
  rewrite Hf, IH. reflexivity.
Qed.

Lemma deduct_winner_total_stake : forall w s0 l,
  total_stake (deduct_winner w s0 l) = total_stake l.
Proof.
  intros w s0 l. unfold deduct_winner. apply total_stake_map_eq.
  intro d. destruct (Nat.eqb (d_id d) w); reflexivity.
Qed.

Lemma deduct_winner_stake_nonneg : forall w s0 l,
  Forall (fun d => 0 <= d_stake d) l -> Forall (fun d => 0 <= d_stake d) (deduct_winner w s0 l).
Proof.
  intros w s0 l Hl. unfold deduct_winner. apply Forall_map.
  rewrite Forall_forall in Hl |- *. intros d Hin.
  destruct (Nat.eqb (d_id d) w); cbn [d_stake]; apply (Hl d Hin).
Qed.

(* tick_mtf preserves total_stake. *)
Lemma tick_mtf_preserves_total_stake : forall st w st',
  tick_mtf st = Some (w, st') -> total_stake st' = total_stake st.
Proof.
  intros st w st' Ht. unfold tick_mtf in Ht.
  destruct (mtf_pick (credit_increment st)) as [w0|] eqn:Hp; [|discriminate].
  injection Ht as <- <-.
  rewrite (total_stake_perm _ _ (move_to_front_perm w0 _)).
  rewrite deduct_winner_total_stake.
  apply credit_increment_total_stake.
Qed.

(* tick_mtf preserves wf_state. *)
Lemma tick_mtf_preserves_wf : forall st w st',
  wf_state st -> tick_mtf st = Some (w, st') -> wf_state st'.
Proof.
  intros st w st' Hwf Ht.
  pose proof (tick_mtf_preserves_total_stake st w st' Ht) as Htot.
  destruct Hwf as [Hstk [Hnd Hpos]].
  unfold tick_mtf in Ht.
  destruct (mtf_pick (credit_increment st)) as [w0|] eqn:Hp; [|discriminate].
  injection Ht as <- <-.
  pose proof (move_to_front_perm w0 (deduct_winner w0 (total_stake (credit_increment st))
                (credit_increment st))) as Hperm.
  split; [|split].
  - (* stakes >= 0 *)
    apply (Permutation_Forall (Permutation_sym Hperm)).
    apply deduct_winner_stake_nonneg.
    unfold credit_increment. apply Forall_map.
    rewrite Forall_forall in Hstk |- *. intros d Hin. cbn [d_stake]. apply (Hstk d Hin).
  - (* NoDup ids *)
    apply (Permutation_NoDup (Permutation_map d_id (Permutation_sym Hperm))).
    rewrite deduct_winner_ids. rewrite credit_increment_d_ids. exact Hnd.
  - (* total_stake > 0 *)
    rewrite Htot. exact Hpos.
Qed.

(* tick_mtf preserves the stake cap. *)
Lemma tick_mtf_preserves_max_stake_third : forall st w st',
  max_stake_third_bound st -> tick_mtf st = Some (w, st') ->
  max_stake_third_bound st'.
Proof.
  intros st w st' Hmst Ht.
  pose proof (tick_mtf_preserves_total_stake st w st' Ht) as Htot.
  unfold max_stake_third_bound in *. rewrite Htot.
  unfold tick_mtf in Ht.
  destruct (mtf_pick (credit_increment st)) as [w0|] eqn:Hp; [|discriminate].
  injection Ht as <- <-.
  rewrite Forall_forall. intros d' Hin'.
  (* d' in move_to_front (deduct ci) -> in deduct ci -> from ci -> from st *)
  apply (Permutation_in _
    (move_to_front_perm w0 (deduct_winner w0 (total_stake (credit_increment st))
       (credit_increment st)))) in Hin'.
  destruct (deduct_winner_in _ _ _ _ Hin') as [dc [Hinc [_ [Hstk' _]]]].
  rewrite Hstk'.
  unfold credit_increment in Hinc. apply in_map_iff in Hinc.
  destruct Hinc as [d_old [Heq Hin_old]]. subst dc. cbn [d_stake].
  rewrite Forall_forall in Hmst. apply (Hmst d_old Hin_old).
Qed.

(* tick_mtf state correspondence: each output delegate comes from an input one,
   credit transformed by +stake (loser) or +stake - S0 (winner). *)
Lemma tick_mtf_state_correspondence : forall st w st' d',
  tick_mtf st = Some (w, st') -> In d' st' ->
  exists d_old, In d_old st /\ d_id d' = d_id d_old /\ d_stake d' = d_stake d_old
    /\ d_credit d' = d_credit d_old + d_stake d_old
      - (if Nat.eqb (d_id d_old) w then total_stake st else 0).
Proof.
  intros st w st' d' Ht Hin'. unfold tick_mtf in Ht.
  destruct (mtf_pick (credit_increment st)) as [w0|] eqn:Hp; [|discriminate].
  injection Ht as Hw Hst'. subst w0 st'.
  apply (Permutation_in _
    (move_to_front_perm w (deduct_winner w (total_stake (credit_increment st))
       (credit_increment st)))) in Hin'.
  destruct (deduct_winner_in _ _ _ _ Hin') as [dc [Hinc [Hid [Hstk Hcred]]]].
  unfold credit_increment in Hinc. apply in_map_iff in Hinc.
  destruct Hinc as [d_old [Heq Hin_old]]. subst dc.
  exists d_old. cbn [d_id d_stake d_credit] in *.
  rewrite credit_increment_total_stake in Hcred.
  repeat split; [exact Hin_old | exact Hid | exact Hstk |].
  rewrite Hcred. lia.
Qed.

(* tick_mtf winner is in st. *)
Lemma tick_mtf_winner_in_state : forall st w st',
  tick_mtf st = Some (w, st') -> exists d_w, In d_w st /\ d_id d_w = w.
Proof.
  intros st w st' Ht. unfold tick_mtf in Ht.
  destruct (mtf_pick (credit_increment st)) as [w0|] eqn:Hp; [|discriminate].
  injection Ht as Hw _. subst w0.
  destruct (mtf_pick_max _ _ Hp) as [dw [Hin [Hid _]]].
  unfold credit_increment in Hin. apply in_map_iff in Hin.
  destruct Hin as [d_old [Heq Hin_old]]. subst dw. cbn [d_id] in Hid.
  exists d_old. split; [exact Hin_old | exact Hid].
Qed.

(* tick_mtf winner has the maximal augmented credit (c+s). *)
Lemma tick_mtf_winner_increment_ge : forall st w st',
  wf_state st -> tick_mtf st = Some (w, st') ->
  forall i_old, In i_old st -> d_id i_old = w ->
  forall e, In e st -> d_credit e + d_stake e <= d_credit i_old + d_stake i_old.
Proof.
  intros st w st' Hwf Ht i_old Hi_in Hi_id e He_in.
  unfold tick_mtf in Ht.
  destruct (mtf_pick (credit_increment st)) as [w0|] eqn:Hp; [|discriminate].
  injection Ht as Hw _. subst w0.
  destruct (mtf_pick_max _ _ Hp) as [dw [Hdw_in [Hdw_id Hdw_ge]]].
  (* e's incremented record is in ci, so its credit (= c+s) <= dw's credit (= winner c+s) *)
  assert (He_ci : In (mkDelegateState (d_id e) (d_stake e) (d_credit e + d_stake e))
                     (credit_increment st)).
  { unfold credit_increment. apply in_map_iff. exists e. split; [reflexivity|exact He_in]. }
  pose proof (Hdw_ge _ He_ci) as Hge. cbn [d_credit] in Hge.
  (* dw's credit = (winner's c+s); dw comes from i_old (same id w, NoDup) *)
  unfold credit_increment in Hdw_in. apply in_map_iff in Hdw_in.
  destruct Hdw_in as [d2 [Hd2eq Hd2in]]. subst dw. cbn [d_id d_credit] in Hdw_id, Hge.
  assert (Hd2_iold : d2 = i_old).
  { destruct Hwf as [_ [Hnd _]].
    apply (nodup_map_d_id_inj st d2 i_old Hnd Hd2in Hi_in).
    rewrite Hdw_id. symmetry. exact Hi_id. }
  subst d2. exact Hge.
Qed.

(* per-step preservation of c < 2*S0 under tick_mtf, given at_most_one_near2S0. *)
Lemma credit_upper_step_mtf : forall st w st',
  wf_state st ->
  at_most_one_near2S0 st ->
  tick_mtf st = Some (w, st') ->
  Forall (fun d => d_credit d < 2 * total_stake st) st ->
  Forall (fun d => d_credit d < 2 * total_stake st') st'.
Proof.
  intros st w st' Hwf Hamo Ht Hupper.
  pose proof (tick_mtf_preserves_total_stake st w st' Ht) as Htot.
  pose proof Hwf as Hwf2. destruct Hwf2 as [Hnn _].
  rewrite Forall_forall in Hupper |- *. intros d' Hd'. rewrite Htot.
  destruct (tick_mtf_state_correspondence st w st' d' Ht Hd')
    as [d_old [Hin_old [_ [_ Hcred]]]].
  pose proof (Hupper d_old Hin_old) as Hc_old.
  pose proof (in_stake_le_total_stake st d_old Hnn Hin_old) as Hs_le.
  rewrite Hcred.
  destruct (Nat.eqb (d_id d_old) w) eqn:Hdw.
  - lia.
  - destruct (Z_lt_le_dec (d_credit d_old + d_stake d_old) (2 * total_stake st))
      as [Hlt | Hge].
    + lia.
    + exfalso.
      destruct (tick_mtf_winner_in_state st w st' Ht) as [d_w [Hdw_in Hdw_id]].
      pose proof (tick_mtf_winner_increment_ge st w st' Hwf Ht d_w Hdw_in Hdw_id
                    d_old Hin_old) as Hwge.
      assert (Hdw_near : 2 * total_stake st <= d_credit d_w + d_stake d_w) by lia.
      pose proof (Hamo d_old d_w Hin_old Hdw_in Hge Hdw_near) as Hid_eq.
      apply Nat.eqb_neq in Hdw. apply Hdw. rewrite Hid_eq. exact Hdw_id.
Qed.

(* INSTANTIATION 2 — the proto move-to-front rule [tick_mtf]. Same modular
   closure as tick, the proto's REAL tie-break (empirical ceiling ~1.46*S0,
   cont. 92; was mis-stated 1.23). *)
Corollary credit_upper_bound_mtf_via_transition :
  forall (P_inv : state -> Prop) st_entry,
  wf_state st_entry ->
  max_stake_third_bound st_entry ->
  (forall d, In d st_entry -> d_credit d = 0) ->
  (forall s, reachable_via tick_mtf st_entry s -> P_inv s -> at_most_one_near2S0 s) ->
  (forall s, reachable_via tick_mtf st_entry s -> P_inv s) ->
  forall st, reachable_via tick_mtf st_entry st ->
  Forall (fun d => d_credit d < 2 * total_stake st) st.
Proof.
  intros P_inv st_entry.
  apply (credit_upper_bound_via_transition tick_mtf P_inv st_entry).
  - exact tick_mtf_preserves_wf.
  - exact tick_mtf_preserves_max_stake_third.
  - intros st w st' Hwf _ Hamo Ht Hb. exact (credit_upper_step_mtf st w st' Hwf Hamo Ht Hb).
Qed.
