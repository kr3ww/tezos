(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** Φ_A — Credit range bound.

    Direct proof of credit_bound via the credit range
      Φ_A(st) := max_d (d_credit d) − min_d (d_credit d)
    avoiding the (α, α) case-A reachability conjecture entirely.

    Empirical basis (sweeps 2026-05-23):
    - Φ_A ≤ 1.61 · S0 across 4.98 M reachable runs under max_stake_third.
    - argmax c wins 76.94 % of ticks.
    - Max gap between argmax-c-wins observed: 14 ticks.
    - min-c-wins refuted as the bounding mechanism (0 % when Φ_A high).

    Strategy:
    - Lemma 1: when argmax c wins, max c drops by ≥ 2·S0/3 (algebraic).
    - Lemma 2: when argmax c does NOT win, max c grows by ≤ S0/3 (algebraic).
    - Lemma 3 (frequency): argmax c wins within K ticks (K bounded by
      function of (S0, s_min, D)).  Empirically K = 14 on a wide range.
      Currently a Section Hypothesis — research-grade.
    - Main theorem: Φ_A < 2·S0 throughout the cycle ⟹ |c_d| < 2·S0.

    Compared to the (α, α) case-A approach, this is more tractable because
    Lemma 3 concerns pick_winner directly (a property of the algorithm),
    not a 4-way combinatorial fact about reachable states. *)

Require Import SwrrSpec.SwrrSpec.
From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.

Open Scope Z_scope.

Section PhiABound.

(* === Section variables (mirroring SwrrSpec's) ===

   We re-introduce the section variables so that [tick] (which is
   parameterised over [order] post-End-SWRRSpec) can be invoked here
   with our local [order]. *)

Variable R : Z.
Hypothesis R_pos : R > 0.

Variable order : delegate -> delegate -> bool.
Hypothesis order_total :
  forall a b : delegate, a <> b -> order a b = true \/ order b a = true.
Hypothesis order_antisym :
  forall a b : delegate, a <> b -> order a b = true -> order b a = false.
Hypothesis order_irrefl : forall d, order d d = false.
Hypothesis order_trans :
  forall a b c, order a b = true -> order b c = true -> order a c = true.

(* === Definitions === *)

(** Max credit across delegates in [st]. *)
Definition max_c (st : state) : Z :=
  match st with
  | [] => 0
  | d :: rest =>
      fold_left (fun acc d' => Z.max acc (d_credit d')) rest (d_credit d)
  end.

(** Min credit across delegates in [st]. *)
Definition min_c (st : state) : Z :=
  match st with
  | [] => 0
  | d :: rest =>
      fold_left (fun acc d' => Z.min acc (d_credit d')) rest (d_credit d)
  end.

(** Φ_A — credit range, the candidate Lyapunov for the cycle-prefix
    direct proof of credit_bound. *)
Definition phi_a (st : state) : Z := max_c st - min_c st.

(* === Helper lemmas on fold_left over Z.max / Z.min === *)

Lemma fold_left_max_ge_seed : forall l z,
  z <= fold_left (fun acc d => Z.max acc (d_credit d)) l z.
Proof.
  induction l as [|d rest IH]; intros z; cbn.
  - lia.
  - specialize (IH (Z.max z (d_credit d))). lia.
Qed.

Lemma fold_left_min_le_seed : forall l z,
  fold_left (fun acc d => Z.min acc (d_credit d)) l z <= z.
Proof.
  induction l as [|d rest IH]; intros z; cbn.
  - lia.
  - specialize (IH (Z.min z (d_credit d))). lia.
Qed.

Lemma fold_left_max_ge_member : forall l z d,
  In d l ->
  d_credit d <= fold_left (fun acc d' => Z.max acc (d_credit d')) l z.
Proof.
  induction l as [|d0 rest IH]; intros z d Hin; cbn.
  - inversion Hin.
  - destruct Hin as [->|Hin].
    + pose proof (fold_left_max_ge_seed rest (Z.max z (d_credit d))).
      pose proof (Z.le_max_r z (d_credit d)). lia.
    + apply IH. exact Hin.
Qed.

Lemma fold_left_min_le_member : forall l z d,
  In d l ->
  fold_left (fun acc d' => Z.min acc (d_credit d')) l z <= d_credit d.
Proof.
  induction l as [|d0 rest IH]; intros z d Hin; cbn.
  - inversion Hin.
  - destruct Hin as [->|Hin].
    + pose proof (fold_left_min_le_seed rest (Z.min z (d_credit d))).
      pose proof (Z.le_min_r z (d_credit d)). lia.
    + apply IH. exact Hin.
Qed.

Lemma max_c_ge_member : forall st d,
  In d st -> d_credit d <= max_c st.
Proof.
  intros st d Hin. unfold max_c.
  destruct st as [|d0 rest]; [inversion Hin|].
  destruct Hin as [->|Hin].
  - apply fold_left_max_ge_seed.
  - apply fold_left_max_ge_member. exact Hin.
Qed.

Lemma min_c_le_member : forall st d,
  In d st -> min_c st <= d_credit d.
Proof.
  intros st d Hin. unfold min_c.
  destruct st as [|d0 rest]; [inversion Hin|].
  destruct Hin as [->|Hin].
  - apply fold_left_min_le_seed.
  - apply fold_left_min_le_member. exact Hin.
Qed.

Lemma fold_left_max_const : forall l z,
  Forall (fun d => d_credit d = z) l ->
  fold_left (fun acc d => Z.max acc (d_credit d)) l z = z.
Proof.
  induction l as [|d rest IH]; intros z Hforall; cbn.
  - reflexivity.
  - apply Forall_cons_iff in Hforall. destruct Hforall as [Hd Hrest].
    rewrite Hd. rewrite Z.max_id.
    apply IH. exact Hrest.
Qed.

Lemma fold_left_min_const : forall l z,
  Forall (fun d => d_credit d = z) l ->
  fold_left (fun acc d => Z.min acc (d_credit d)) l z = z.
Proof.
  induction l as [|d rest IH]; intros z Hforall; cbn.
  - reflexivity.
  - apply Forall_cons_iff in Hforall. destruct Hforall as [Hd Hrest].
    rewrite Hd. rewrite Z.min_id.
    apply IH. exact Hrest.
Qed.

(* === Helpers for the sum-zero bounds on min_c and max_c === *)

Lemma sum_credits_pos_when_all_pos : forall st,
  st <> [] ->
  Forall (fun d => d_credit d > 0) st ->
  sum_credits st > 0.
Proof.
  induction st as [|d rest IH]; intros Hne Hall; [contradiction|].
  inversion Hall as [|? ? Hd Hrest]; subst.
  rewrite sum_credits_cons.
  destruct rest as [|d' rest'].
  - unfold sum_credits. cbn. lia.
  - assert (Hne' : d' :: rest' <> []) by discriminate.
    specialize (IH Hne' Hrest). lia.
Qed.

Lemma sum_credits_neg_when_all_neg : forall st,
  st <> [] ->
  Forall (fun d => d_credit d < 0) st ->
  sum_credits st < 0.
Proof.
  induction st as [|d rest IH]; intros Hne Hall; [contradiction|].
  inversion Hall as [|? ? Hd Hrest]; subst.
  rewrite sum_credits_cons.
  destruct rest as [|d' rest'].
  - unfold sum_credits. cbn. lia.
  - assert (Hne' : d' :: rest' <> []) by discriminate.
    specialize (IH Hne' Hrest). lia.
Qed.

(* Constructive: ¬Forall P l ⟹ ∃ x ∈ l, ¬ P x, when P is decidable. *)
Lemma not_forall_implies_exists_neg :
  forall (P : delegate_state -> Prop) (l : state),
  (forall x : delegate_state, {P x} + {~ P x}) ->
  ~ Forall P l -> Exists (fun x => ~ P x) l.
Proof.
  intros P l Pdec Hnf.
  induction l as [|x rest IH].
  - exfalso. apply Hnf. constructor.
  - destruct (Pdec x) as [HPx|HnPx].
    + apply Exists_cons_tl. apply IH. intros Hf. apply Hnf. constructor; assumption.
    + apply Exists_cons_hd. exact HnPx.
Qed.

Lemma min_c_le_zero_when_sum_zero : forall st,
  st <> [] -> sum_credits st = 0 -> min_c st <= 0.
Proof.
  intros st Hne Hsum.
  destruct (Forall_dec (fun d => d_credit d > 0)
              (fun d => Z_gt_dec (d_credit d) 0) st) as [Hall|Hnall].
  - pose proof (sum_credits_pos_when_all_pos st Hne Hall). lia.
  - assert (Hex : Exists (fun d => ~ d_credit d > 0) st).
    { apply not_forall_implies_exists_neg; [|exact Hnall].
      intros x. apply Z_gt_dec. }
    apply Exists_exists in Hex. destruct Hex as [d [Hin Hno]].
    pose proof (min_c_le_member st d Hin). lia.
Qed.

Lemma max_c_ge_zero_when_sum_zero : forall st,
  st <> [] -> sum_credits st = 0 -> 0 <= max_c st.
Proof.
  intros st Hne Hsum.
  destruct (Forall_dec (fun d => d_credit d < 0)
              (fun d => Z_lt_dec (d_credit d) 0) st) as [Hall|Hnall].
  - pose proof (sum_credits_neg_when_all_neg st Hne Hall). lia.
  - assert (Hex : Exists (fun d => ~ d_credit d < 0) st).
    { apply not_forall_implies_exists_neg; [|exact Hnall].
      intros x. apply Z_lt_dec. }
    apply Exists_exists in Hex. destruct Hex as [d [Hin Hno]].
    pose proof (max_c_ge_member st d Hin). lia.
Qed.

(* =========================================================================
   Σ c_d² Lyapunov machinery — Option B (2026-05-23)

   Empirical basis: experiments/a2_sweep/lyapunov_boundedness_screen.ml
   (520K scenarios, 624M ticks, S0 ∈ [10, 150], partition cap 1000):

   - Σc² has a clean sub-level-set property at K = ½·S0².
     Below K: Σc² grows on average; above K: strictly shrinks.
     Bucket [0.50, 0.75)·S0² avg-Δ = −34; [0.75, 1.00) avg-Δ = −1357.
   - Σc² ≥ 2·S0² is empirically unreachable — bucket [2.00, ∞) is EMPTY
     across all 624M observed ticks.

   The Section [Hypothesis] [sigma_csq_sublevel_set] axiomatizes the
   per-tick local form of this property.  Formally proving it requires
   the same credit-stake anti-correlation content as the (α, α) chain
   used by [credit_bound], so this is a *relocation* of the residual
   to a structurally simpler form — single per-tick conditional, no
   n-tick history, no h-1 inversion, no named-three exclusion.

   Trade-off accepted: the resulting [phi_a_bound] / [credit_bound_via_phi_a]
   constants are looser than the credit-bound chain's 2·S0 (closer to
   ~3·S0 once jump and inductive slack are accounted for).  See project
   memory [project-swrr-phia-session] for the rationale and the
   strategic comparison with credit_bound's discharged W1/W2 Hypotheses.
   ========================================================================= *)

(** Per-delegate squared credit. *)
Definition c_squared (d : delegate_state) : Z := d_credit d * d_credit d.

(** Σ c_d² across the state — the candidate Lyapunov for Option B. *)
Definition sum_csquared (st : state) : Z :=
  fold_left (fun acc d => acc + c_squared d) st 0.

Lemma sum_csquared_cons : forall d st,
  sum_csquared (d :: st) = c_squared d + sum_csquared st.
Proof.
  intros d st. unfold sum_csquared.
  cbn. rewrite (fold_left_add_split c_squared st (c_squared d)).
  reflexivity.
Qed.

Lemma c_squared_nonneg : forall d, 0 <= c_squared d.
Proof. intros d. unfold c_squared. apply Z.square_nonneg. Qed.

Lemma sum_csquared_nonneg : forall st, 0 <= sum_csquared st.
Proof.
  induction st as [|d rest IH]; [reflexivity|].
  rewrite sum_csquared_cons.
  pose proof (c_squared_nonneg d). lia.
Qed.

(** Σc² = 0 at clean genesis (all credits zero). *)
Lemma sum_csquared_clean_genesis : forall st,
  (forall d, In d st -> d_credit d = 0) ->
  sum_csquared st = 0.
Proof.
  induction st as [|d rest IH]; intros Hzero; [reflexivity|].
  rewrite sum_csquared_cons.
  assert (Hd : d_credit d = 0) by (apply Hzero; left; reflexivity).
  unfold c_squared. rewrite Hd.
  rewrite IH; [lia|].
  intros x Hx. apply Hzero. right. exact Hx.
Qed.

(** Each individual c_d² is ≤ Σc² (because every other term is ≥ 0). *)
Lemma c_squared_le_sum_csquared : forall st d,
  In d st -> c_squared d <= sum_csquared st.
Proof.
  induction st as [|d0 rest IH]; intros d Hin; [inversion Hin|].
  rewrite sum_csquared_cons.
  destruct Hin as [->|Hin].
  - pose proof (sum_csquared_nonneg rest). lia.
  - pose proof (IH d Hin). pose proof (c_squared_nonneg d0). lia.
Qed.

(** max_c² ≤ Σc² for nonempty state.  Together with [sum_csquared] being
    bounded above by some K·S0², this gives an absolute bound on |max_c|
    via |max_c| ≤ √Σc² ≤ √K·S0.  Symmetric argument bounds |min_c|. *)
Lemma max_c_squared_le_sum_csquared : forall st,
  st <> [] ->
  max_c st * max_c st <= sum_csquared st.
Proof.
  intros st Hne.
  destruct st as [|d0 rest]; [contradiction|].
  (* max_c is the d_credit of some delegate in (d0 :: rest); pin which one
     by induction-free reasoning on fold_left of Z.max. *)
  assert (Hmax_in : exists d, In d (d0 :: rest) /\ d_credit d = max_c (d0 :: rest)).
  { clear Hne.
    revert d0.
    induction rest as [|d1 rest' IHr]; intros d0.
    - exists d0. split; [left; reflexivity|]. unfold max_c. cbn. reflexivity.
    - unfold max_c. cbn [fold_left].
      destruct (Z_le_gt_dec (d_credit d0) (d_credit d1)) as [Hle|Hgt].
      + rewrite Z.max_r by exact Hle.
        destruct (IHr d1) as [d [Hin Heq]].
        exists d. split.
        * destruct Hin as [->|Hin]; [right; left; reflexivity|].
          right; right; exact Hin.
        * exact Heq.
      + rewrite Z.max_l by lia.
        destruct (IHr d0) as [d [Hin Heq]].
        exists d. split.
        * destruct Hin as [->|Hin]; [left; reflexivity|].
          right; right; exact Hin.
        * exact Heq. }
  destruct Hmax_in as [d [Hin Heq]].
  rewrite <- Heq. change (d_credit d * d_credit d) with (c_squared d).
  apply c_squared_le_sum_csquared. exact Hin.
Qed.

(** Symmetric: min_c² ≤ Σc² for nonempty state. *)
Lemma min_c_squared_le_sum_csquared : forall st,
  st <> [] ->
  min_c st * min_c st <= sum_csquared st.
Proof.
  intros st Hne.
  destruct st as [|d0 rest]; [contradiction|].
  assert (Hmin_in : exists d, In d (d0 :: rest) /\ d_credit d = min_c (d0 :: rest)).
  { clear Hne.
    revert d0.
    induction rest as [|d1 rest' IHr]; intros d0.
    - exists d0. split; [left; reflexivity|]. unfold min_c. cbn. reflexivity.
    - unfold min_c. cbn [fold_left].
      destruct (Z_le_gt_dec (d_credit d0) (d_credit d1)) as [Hle|Hgt].
      + rewrite Z.min_l by exact Hle.
        destruct (IHr d0) as [d [Hin Heq]].
        exists d. split.
        * destruct Hin as [->|Hin]; [left; reflexivity|].
          right; right; exact Hin.
        * exact Heq.
      + rewrite Z.min_r by lia.
        destruct (IHr d1) as [d [Hin Heq]].
        exists d. split.
        * destruct Hin as [->|Hin]; [right; left; reflexivity|].
          right; right; exact Hin.
        * exact Heq. }
  destruct Hmin_in as [d [Hin Heq]].
  rewrite <- Heq. change (d_credit d * d_credit d) with (c_squared d).
  apply c_squared_le_sum_csquared. exact Hin.
Qed.

(* === Helper definitions and bounds for the per-tick jump algebra === *)

(** Σ s_d² across the state. *)
Definition sum_sq_stakes (st : state) : Z :=
  fold_left (fun acc d => acc + d_stake d * d_stake d) st 0.

(** Σ c_d · s_d — the B cross-term in the per-tick Σc² decomposition. *)
Definition sum_cross_cs (st : state) : Z :=
  fold_left (fun acc d => acc + d_credit d * d_stake d) st 0.

Lemma sum_sq_stakes_cons : forall d st,
  sum_sq_stakes (d :: st) = d_stake d * d_stake d + sum_sq_stakes st.
Proof.
  intros d st. unfold sum_sq_stakes.
  cbn. rewrite (fold_left_add_split (fun d' => d_stake d' * d_stake d') st
                                    (d_stake d * d_stake d)).
  reflexivity.
Qed.

Lemma sum_cross_cs_cons : forall d st,
  sum_cross_cs (d :: st) = d_credit d * d_stake d + sum_cross_cs st.
Proof.
  intros d st. unfold sum_cross_cs.
  cbn. rewrite (fold_left_add_split (fun d' => d_credit d' * d_stake d') st
                                    (d_credit d * d_stake d)).
  reflexivity.
Qed.

Lemma sum_sq_stakes_nonneg : forall st, 0 <= sum_sq_stakes st.
Proof.
  induction st as [|d rest IH]; [reflexivity|].
  rewrite sum_sq_stakes_cons.
  pose proof (Z.square_nonneg (d_stake d)). lia.
Qed.

(** Sum of nonneg-stake list is nonneg. *)
Lemma total_stake_nonneg : forall st,
  Forall (fun d => 0 <= d_stake d) st -> 0 <= total_stake st.
Proof.
  induction st as [|d rest IH]; intros Hall; [reflexivity|].
  rewrite total_stake_cons.
  apply Forall_cons_iff in Hall. destruct Hall as [Hd Hrest].
  specialize (IH Hrest). lia.
Qed.

(** Each individual stake is ≤ the total stake, when all stakes are nonneg. *)
Lemma d_stake_le_total_of_forall : forall st d,
  Forall (fun d' => 0 <= d_stake d') st ->
  In d st -> d_stake d <= total_stake st.
Proof.
  induction st as [|d0 rest IH]; intros d Hall Hin; [inversion Hin|].
  rewrite total_stake_cons.
  apply Forall_cons_iff in Hall. destruct Hall as [Hd0 Hrest].
  destruct Hin as [->|Hin].
  - pose proof (total_stake_nonneg rest Hrest). lia.
  - specialize (IH d Hrest Hin). lia.
Qed.

(** Specialised form from [wf_state]. *)
Lemma d_stake_le_total : forall st d,
  wf_state st -> In d st -> d_stake d <= total_stake st.
Proof.
  intros st d [Hall _] Hin. apply (d_stake_le_total_of_forall st d Hall Hin).
Qed.

(** Stakes-nonneg extracted from wf_state. *)
Lemma wf_state_stakes_nonneg : forall st d,
  wf_state st -> In d st -> 0 <= d_stake d.
Proof.
  intros st d [Hall _] Hin.
  rewrite Forall_forall in Hall. apply Hall. exact Hin.
Qed.

(** Helper with S0 abstracted, so the IH carries the same S0 through the
    recursion: if every stake is in [0, S0], then Σ s_d² ≤ S0 · Σ s_d. *)
Lemma sum_sq_stakes_le_helper : forall st S0,
  Forall (fun d => 0 <= d_stake d /\ d_stake d <= S0) st ->
  sum_sq_stakes st <= S0 * total_stake st.
Proof.
  induction st as [|d rest IH]; intros S0 Hall.
  - cbn. lia.
  - rewrite sum_sq_stakes_cons, total_stake_cons.
    apply Forall_cons_iff in Hall. destruct Hall as [[Hd_nn Hd_le] Hrest].
    specialize (IH _ Hrest). nia.
Qed.

(** Σ s_d² ≤ S0² under wf_state. *)
Lemma sum_sq_stakes_le_total_sq : forall st,
  wf_state st ->
  sum_sq_stakes st <= total_stake st * total_stake st.
Proof.
  intros st Hwf.
  apply sum_sq_stakes_le_helper.
  rewrite Forall_forall. intros d Hd. split.
  - apply (wf_state_stakes_nonneg _ _ Hwf Hd).
  - apply (d_stake_le_total _ _ Hwf Hd).
Qed.

(* === Winner-credit-plus-stake lower bound ===

   The winner of a tick is the argmax of c + s on [credit_increment st].
   Under sum_credits st = 0 and wf_state st, we have
     Σ (c + s) = sum_credits + total_stake = total_stake > 0
   so at least one delegate has c + s > 0.  By argmax, the winner does too. *)

(** Sum of credits is ≤ 0 when every credit is ≤ 0. *)
Lemma sum_credits_nonpos_when_all_nonpos : forall st,
  Forall (fun d => d_credit d <= 0) st ->
  sum_credits st <= 0.
Proof.
  induction st as [|d rest IH]; intros Hall; [reflexivity|].
  rewrite sum_credits_cons.
  apply Forall_cons_iff in Hall. destruct Hall as [Hd Hrest].
  specialize (IH Hrest). lia.
Qed.

(** Contrapositive: sum > 0 implies some delegate has strictly positive credit. *)
Lemma sum_credits_pos_implies_exists_pos : forall st,
  sum_credits st > 0 -> exists d, In d st /\ 0 < d_credit d.
Proof.
  intros st Hsum.
  destruct (Forall_dec (fun d => d_credit d <= 0)
              (fun d => Z_le_dec (d_credit d) 0) st) as [Hall|Hnall].
  - pose proof (sum_credits_nonpos_when_all_nonpos st Hall). lia.
  - assert (Hex : Exists (fun d => ~ d_credit d <= 0) st).
    { apply not_forall_implies_exists_neg; [|exact Hnall].
      intros x. apply Z_le_dec. }
    apply Exists_exists in Hex. destruct Hex as [d [Hin Hno]].
    exists d. split; [exact Hin|lia].
Qed.

(** The winner of a tick has c_w + s_w > 0 (strictly), under wf_state +
    sum_credits = 0.  This is the lower bound needed to drop the
    -2·S0·(c_w + s_w) term in the per-tick Σc² jump bound. *)
Lemma winner_credit_plus_stake_pos : forall st w st',
  wf_state st ->
  sum_credits st = 0 ->
  tick order st = Some (w, st') ->
  exists d_w, In d_w st /\ d_id d_w = w /\ 0 < d_credit d_w + d_stake d_w.
Proof.
  intros st w st' Hwf Hsum Htick.
  unfold tick in Htick.
  destruct (pick_winner order (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- <-.
  (* Σ d_credit (credit_increment st) = sum_credits st + total_stake st > 0. *)
  pose proof (credit_increment_sum_credits st) as Hci_sum.
  destruct Hwf as [Hstk [Hnd Hts]].
  assert (Hci_pos : sum_credits (credit_increment st) > 0) by lia.
  destruct (sum_credits_pos_implies_exists_pos _ Hci_pos) as [d' [Hd'_in Hd'_pos]].
  destruct (pick_winner_max order _ _ Hpw d' Hd'_in)
    as [d_w_inc [Hd_w_in [Hd_w_id Hle]]].
  (* d_w_inc lives in credit_increment st; lift back to the original
     delegate in st via [in_map_iff]. *)
  unfold credit_increment in Hd_w_in.
  apply in_map_iff in Hd_w_in.
  destruct Hd_w_in as [d_w_orig [Hd_eq Hd_orig_in]].
  exists d_w_orig.
  split; [exact Hd_orig_in|].
  rewrite <- Hd_eq in Hd_w_id, Hle. cbn in Hd_w_id, Hle.
  split; [exact Hd_w_id|lia].
Qed.

(* === Closure attempt for the Σc² sub-level-set =========================

   Goal: prove [sigma_csq_sublevel_set] from wf_state + max_stake_third +
   sum_credits = 0 alone, eliminating the Hypothesis and reducing the
   project to zero research-grade assumptions.

   By [sum_csquared_post_tick_decomp]:
     Δ(Σc²) = 2·B + Σs² − 2·S0·(c_w + s_w) + S0²
   where B = sum_cross_cs st, S0 = total_stake st.

   For Δ ≤ 0 when Σc² ≥ S0²/2, the algebraic chain needs:
     2·B ≤ 2·S0·(c_w + s_w) − Σs² − S0²
   With available bounds:
     - Σs² ≤ S0²/3                          (max_stake_third)
     - c_w + s_w ≥ max_c                    (pick_winner_max + s_w ≥ 0)
     - max_c² ≥ Σc²/D ≥ S0²/(2·D)           (Cauchy / squared bound)
       ⟹ max_c ≥ S0/√(2·D), so c_w + s_w ≥ S0/√(2·D) — D-DEPENDENT
   For closure we need: 2·B ≤ 2·S0·max_c − S0²/3 − S0².
   Even with the loose AM-GM bound 2·B ≤ Σc² + Σs²:
     Σc² + S0²/3 ≤ 2·S0·max_c − S0²/3 − S0² ⟹ max_c ≥ (Σc² + 5·S0²/3) / (2·S0)
   For Σc² ≥ S0²/2: max_c ≥ S0/4 + 5·S0/6 = 13·S0/12 ≈ 1.08·S0.
   But credit_bound gives only |c_d| < S0, so max_c < S0 < 13·S0/12.  Fail.

   Cauchy-Schwarz on the cross-term: |B| ≤ √(Σc²·Σs²) ≤ S0/√3·√Σc².
   For Σc² ≤ 4·S0² (global bound): |B| ≤ 1.155·S0².  Required: B ≤ S0²/12
   (using max_c ≥ 3·S0/4).  Loose by ~14×.

   Both attacks fail because in HIGH-Σc² reachable states the empirical
   facts are:
     - max_c ≈ S0 (not just ≥ S0/√(2·D))    — concentration
     - B < 0 (anti-correlation)              — credit/stake anti-correlation
   Neither is derivable from wf_state + max_stake_third + sum_credits = 0
   alone; both require structural reachability content equivalent to the
   win-count integrality used by [bracket_inv] / the (α, α) chain.

   The axiom-free decomposition [sum_csquared_post_tick_decomp] (proved
   below) makes the algebraic content concrete; only the closure step
   from there to Δ ≤ 0 requires the structural Hypothesis.

   Conclusion: [sigma_csq_sublevel_set] remains a Section Hypothesis. *)

(* === Section Hypothesis — per-tick sub-level-set for Σc² === *)

(** Per-tick sub-level-set property for Σc².

    Empirical statement: whenever Σc²(st) ≥ ½·S0², any single tick from
    [st] does not increase Σc².  Equivalent integer form below (multiply
    by 2 to avoid rationals).

    Status: Section Hypothesis (research-grade).  Empirically validated
    across 624M ticks (see header comment).  Formal proof would require
    credit-stake anti-correlation content equivalent to the Nemkovych
    structural relation / win-count integrality residual underlying
    [credit_bound]'s (α, α) chain.

    Compared to the prior W1/W2-narrowed
    [alpha_alpha_caseA_combinatorial_narrow] (retired 2026-05-24
    cont. 41 in favor of the uniform-D [credit_bound] Section
    Hypothesis — see DIVERGENCE_FINDINGS.md §F-02 History):
    - This Hypothesis: single per-tick conditional, no n-tick history.
    - That Hypothesis: 4-way combinatorial fact + h-1 inversion + named-
      three exclusion + bracket_inv at all earlier steps.
    The structural simplicity was the engineering motivation for the
    Option B chain at the time the Hypothesis was introduced; both
    Hypotheses now superseded — Option B by refutation (§R-02),
    [alpha_alpha_caseA_combinatorial_narrow] by the DeltaInv chain. *)
Hypothesis sigma_csq_sublevel_set :
  forall (st : state) (w : delegate) (st' : state),
    wf_state st ->
    max_stake_third_bound st ->
    sum_credits st = 0 ->
    2 * sum_csquared st >= total_stake st * total_stake st ->
    tick order st = Some (w, st') ->
    sum_csquared st' <= sum_csquared st.

(* === Per-tick Σc² jump bound ===

   Algebraic derivation:

     Δ(Σc²) = 2·B + Σs² − 2·S0·(c_w + s_w) + S0²

   where B = Σ c_d·s_d and w is the winner (argmax of c+s on
   [credit_increment st]).  Bounds:

   - Σs² ≤ S0² (each s_d ∈ [0, S0] under wf_state).
   - c_w + s_w > 0 (from sum_credits = 0 + nonempty + argmax).
     Hence −2·S0·(c_w + s_w) ≤ 0.
   - 2·B ≤ Σc² + Σs² (pointwise AM-GM: 2·c·s ≤ c² + s²).

   Combining:
     Δ ≤ Σc² + 2·Σs² + S0² ≤ Σc² + 3·S0².
   So sum_csquared(st') = sum_csquared(st) + Δ ≤ 2·Σc² + 3·S0². *)

(** After credit_increment, Σc² gains the cross-term and the sum of
    stake squares (binomial expansion of (c + s)²). *)
Lemma sum_csquared_credit_increment : forall st,
  sum_csquared (credit_increment st)
    = sum_csquared st + 2 * sum_cross_cs st + sum_sq_stakes st.
Proof.
  induction st as [|d rest IH].
  - reflexivity.
  - unfold credit_increment. cbn [map].
    rewrite sum_csquared_cons.
    fold (credit_increment rest). rewrite IH.
    rewrite sum_csquared_cons, sum_cross_cs_cons, sum_sq_stakes_cons.
    unfold c_squared. cbn [d_credit d_stake]. nia.
Qed.

(** Σc² after winner-deduction = Σc²(pre-deduct) − 2·c_w·S0 + S0². *)
Lemma sum_csquared_deduct_winner :
  forall (l : list delegate_state) (winner : delegate) (S0 : Z) (d_w : delegate_state),
  NoDup (map d_id l) ->
  In d_w l ->
  d_id d_w = winner ->
  sum_csquared (map (fun d => if Nat.eqb (d_id d) winner
                              then mkDelegateState (d_id d) (d_stake d) (d_credit d - S0)
                              else d) l)
  = sum_csquared l - 2 * d_credit d_w * S0 + S0 * S0.
Proof.
  induction l as [|d rest IH]; intros winner S0 d_w Hnd Hin Hid; cbn in Hin.
  - exfalso. exact Hin.
  - cbn in Hnd. apply NoDup_cons_iff in Hnd.
    destruct Hnd as [Hnotin Hnd_rest].
    destruct Hin as [Heq|Hin].
    + (* d_w = d : head case. *)
      assert (Hdid_eq : Nat.eqb (d_id d) winner = true).
      { rewrite Nat.eqb_eq. rewrite <- Hid. rewrite Heq. reflexivity. }
      cbn [map]. rewrite Hdid_eq.
      assert (Hnotin' : ~ In winner (map d_id rest)).
      { rewrite <- Hid. rewrite <- Heq. exact Hnotin. }
      rewrite (map_deduct_no_winner rest winner S0 Hnotin').
      rewrite !sum_csquared_cons. unfold c_squared.
      cbn [d_credit d_stake]. rewrite Heq. nia.
    + (* d_w ∈ rest : recursive case. *)
      assert (Hdid_neq : Nat.eqb (d_id d) winner = false).
      { apply Nat.eqb_neq. intros He.
        apply Hnotin. rewrite He. rewrite <- Hid.
        apply in_map. exact Hin. }
      cbn [map]. rewrite Hdid_neq.
      rewrite !sum_csquared_cons.
      rewrite (IH winner S0 d_w Hnd_rest Hin Hid). lia.
Qed.

(** Exact algebraic decomposition of Σc² across a single tick.  Axiom-free.

    sum_csquared st' = sum_csquared st + 2·B + Σs² − 2·S0·(c_w + s_w) + S0²

    where B = sum_cross_cs st, Σs² = sum_sq_stakes st, S0 = total_stake st,
    and d_w is the unique delegate in [st] with [d_id d_w = w].  This is
    the per-tick identity that drives every Σc²-based bound. *)
Lemma sum_csquared_post_tick_decomp : forall st w st',
  wf_state st ->
  tick order st = Some (w, st') ->
  exists d_w, In d_w st /\ d_id d_w = w /\
    sum_csquared st' = sum_csquared st + 2 * sum_cross_cs st + sum_sq_stakes st
                       - 2 * (d_credit d_w + d_stake d_w) * total_stake st
                       + total_stake st * total_stake st.
Proof.
  intros st w st' Hwf Htick.
  unfold tick in Htick.
  destruct (pick_winner order (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  pose proof (pick_winner_in_ids _ _ _ Hpw) as Hwin_in_inc.
  rewrite credit_increment_d_ids in Hwin_in_inc.
  apply in_map_iff in Hwin_in_inc.
  destruct Hwin_in_inc as [d_w_orig [Hd_w_orig_id Hd_w_orig_in]].
  injection Htick as <- <-.
  exists d_w_orig.
  split; [exact Hd_w_orig_in|].
  split; [exact Hd_w_orig_id|].
  set (d_w_inc := mkDelegateState (d_id d_w_orig) (d_stake d_w_orig)
                                  (d_credit d_w_orig + d_stake d_w_orig)).
  assert (Hd_w_inc_in : In d_w_inc (credit_increment st)).
  { unfold d_w_inc, credit_increment. apply in_map_iff.
    exists d_w_orig. split; [reflexivity|exact Hd_w_orig_in]. }
  assert (Hd_w_inc_id : d_id d_w_inc = winner)
    by (unfold d_w_inc; cbn; exact Hd_w_orig_id).
  destruct Hwf as [_ [Hnd _]].
  assert (Hnd_inc : NoDup (map d_id (credit_increment st)))
    by (rewrite credit_increment_d_ids; exact Hnd).
  set (S0 := total_stake (credit_increment st)).
  pose proof (sum_csquared_deduct_winner (credit_increment st) winner S0 d_w_inc
                Hnd_inc Hd_w_inc_in Hd_w_inc_id) as Hdeduct.
  unfold d_w_inc in Hdeduct. cbn [d_credit] in Hdeduct.
  rewrite Hdeduct.
  rewrite sum_csquared_credit_increment.
  pose proof (credit_increment_total_stake st) as Hci_ts.
  unfold S0. rewrite Hci_ts.
  ring.
Qed.

(** AM-GM applied pointwise + summed: 2·Σ c_d·s_d ≤ Σ c_d² + Σ s_d². *)
Lemma two_sum_cross_cs_le : forall st,
  2 * sum_cross_cs st <= sum_csquared st + sum_sq_stakes st.
Proof.
  induction st as [|d rest IH].
  - cbn. lia.
  - rewrite sum_cross_cs_cons, sum_csquared_cons, sum_sq_stakes_cons.
    unfold c_squared.
    pose proof (Z.square_nonneg (d_credit d - d_stake d)) as Hamgm.
    nia.
Qed.

(** Symmetric: −2·Σ c_d·s_d ≤ Σ c_d² + Σ s_d² (used to bound from below). *)
Lemma neg_two_sum_cross_cs_le : forall st,
  -(2 * sum_cross_cs st) <= sum_csquared st + sum_sq_stakes st.
Proof.
  induction st as [|d rest IH].
  - cbn. lia.
  - rewrite sum_cross_cs_cons, sum_csquared_cons, sum_sq_stakes_cons.
    unfold c_squared.
    pose proof (Z.square_nonneg (d_credit d + d_stake d)) as Hamgm.
    nia.
Qed.

(** Main per-tick Σc² jump bound: under wf_state + sum_credits = 0,
    sum_csquared at most doubles plus 3·S0² per tick.  Algebraic.
    No max_stake_third required.

    The 3·S0² constant comes from 2·Σs² + S0² ≤ 2·S0² + S0² = 3·S0².
    Under max_stake_third, Σs² ≤ S0²/3 tightens this to 5·S0²/3, but
    the rounding to integer form gives the same Φ_A integer bound
    so the looser form is used here for proof simplicity. *)
Lemma tick_sum_csquared_jump_bound : forall st w st',
  wf_state st ->
  sum_credits st = 0 ->
  tick order st = Some (w, st') ->
  sum_csquared st' <= 2 * sum_csquared st + 3 * total_stake st * total_stake st.
Proof.
  intros st w st' Hwf Hsum Htick.
  (* Step 1: locate the winner's pre-tick c + s value. *)
  destruct (winner_credit_plus_stake_pos st w st' Hwf Hsum Htick)
    as [d_w [Hd_w_in [Hd_w_id Hd_w_pos]]].
  (* Step 2: unfold tick to expose st' = map deduct (credit_increment st). *)
  unfold tick in Htick.
  destruct (pick_winner order (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  injection Htick as <- <-.
  (* Step 3: bridge d_w in st ↔ d_w_inc in credit_increment st. *)
  set (d_w_inc := mkDelegateState (d_id d_w) (d_stake d_w)
                                  (d_credit d_w + d_stake d_w)).
  assert (Hd_w_inc_in : In d_w_inc (credit_increment st)).
  { unfold d_w_inc, credit_increment. apply in_map_iff.
    exists d_w. split; [reflexivity|exact Hd_w_in]. }
  assert (Hd_w_inc_id : d_id d_w_inc = winner)
    by (unfold d_w_inc; cbn; exact Hd_w_id).
  (* Step 4: apply sum_csquared_deduct_winner to the credit-incremented state. *)
  pose proof (credit_increment_d_ids st) as Hci_ids.
  destruct Hwf as [Hstk [Hnd Hts]].
  assert (Hnd_inc : NoDup (map d_id (credit_increment st)))
    by (rewrite Hci_ids; exact Hnd).
  set (S0 := total_stake (credit_increment st)).
  pose proof (sum_csquared_deduct_winner (credit_increment st) winner S0 d_w_inc
                Hnd_inc Hd_w_inc_in Hd_w_inc_id) as Hdeduct.
  (* The post-deduct sum_csquared equals what we computed in Hdeduct. *)
  cbn [d_credit] in Hdeduct.
  unfold d_w_inc in Hdeduct. cbn [d_credit] in Hdeduct.
  (* Step 5: substitute credit_increment formula and Σs² ≤ S0² and 0 < c_w+s_w. *)
  rewrite Hdeduct.
  rewrite sum_csquared_credit_increment.
  pose proof (two_sum_cross_cs_le st) as Hcross.
  pose proof (sum_sq_stakes_le_total_sq st (conj Hstk (conj Hnd Hts))) as Hsq.
  pose proof (credit_increment_total_stake st) as Hci_ts.
  unfold S0. rewrite Hci_ts.
  pose proof Hd_w_pos as Hpos.
  nia.
Qed.

(* === Global Σc² bound (induction on is_valid_cycle_entry / reachable) === *)

(** Clean genesis has sum_credits = 0, and tick preserves it. *)
Lemma is_valid_cycle_entry_sum_credits_zero : forall st_entry,
  is_valid_cycle_entry order st_entry -> sum_credits st_entry = 0.
Proof.
  induction 1 as [st Hwf _ Hzero | st w st' Hvalid IH Htick].
  - clear Hwf. induction st as [|d rest IHst]; [reflexivity|].
    rewrite sum_credits_cons.
    assert (Hd0 : d_credit d = 0) by (apply Hzero; left; reflexivity).
    rewrite Hd0, IHst; [lia|].
    intros x Hx. apply Hzero. right. exact Hx.
  - assert (Hwf_st : wf_state st)
      by (eapply is_valid_cycle_entry_wf; eassumption).
    rewrite (tick_preserves_sum_credits _ _ _ _ Hwf_st Htick). exact IH.
Qed.

(** Σc²(st) ≤ 4·S0² for every state reachable from clean genesis under
    [is_valid_cycle_entry].  Proof by induction:
    - Clean genesis: Σc² = 0 ≤ 4·S0² trivially.
    - reach_step: case-split on whether 2·Σc²(st) ≥ S0² (the Hypothesis
      threshold).  Below: jump bound gives Σc²(st') ≤ 2·Σc²(st) + 3·S0²
      < S0² + 3·S0² = 4·S0².  Above: the Hypothesis fires and gives
      Σc²(st') ≤ Σc²(st) ≤ 4·S0² by IH.  Both branches preserve the
      invariant. *)
Lemma sum_csquared_valid_entry_bound : forall st_entry,
  is_valid_cycle_entry order st_entry ->
  sum_csquared st_entry <= 4 * total_stake st_entry * total_stake st_entry.
Proof.
  induction 1 as [st Hwf _ Hzero | st w st' Hvalid IH Htick].
  - rewrite (sum_csquared_clean_genesis st Hzero).
    pose proof (Z.square_nonneg (total_stake st)). nia.
  - assert (Hwf_st : wf_state st)
      by (eapply is_valid_cycle_entry_wf; eassumption).
    assert (Hmst : max_stake_third_bound st)
      by (eapply is_valid_cycle_entry_max_stake_bound; eassumption).
    assert (Hsum : sum_credits st = 0)
      by (eapply is_valid_cycle_entry_sum_credits_zero; eassumption).
    assert (Hts : total_stake st' = total_stake st)
      by (apply (tick_preserves_total_stake _ _ _ _ Htick)).
    rewrite Hts.
    destruct (Z_lt_le_dec (2 * sum_csquared st)
                          (total_stake st * total_stake st))
      as [Hbelow | Habove].
    + pose proof (tick_sum_csquared_jump_bound _ _ _ Hwf_st Hsum Htick) as Hjump.
      lia.
    + assert (Habove' : 2 * sum_csquared st >= total_stake st * total_stake st)
        by lia.
      pose proof (sigma_csq_sublevel_set st w st' Hwf_st Hmst Hsum Habove' Htick)
        as Hsub.
      lia.
Qed.

(** Wrapper for reachable_in_cycle: reachable states inherit the bound. *)
Lemma sum_csquared_reachable_bound : forall st_entry st,
  is_valid_cycle_entry order st_entry ->
  reachable_in_cycle order st_entry st ->
  sum_csquared st <= 4 * total_stake st_entry * total_stake st_entry.
Proof.
  intros st_entry st Hvalid Hreach.
  (* Establish total_stake invariance BEFORE introducing st-dependent
     hypotheses, so [induction Hreach] doesn't generalize over them. *)
  assert (Hts : total_stake st = total_stake st_entry).
  { induction Hreach as [|st0 w st0' _ IHr Htick]; [reflexivity|].
    rewrite (tick_preserves_total_stake _ _ _ _ Htick). exact IHr. }
  assert (Hvalid_st : is_valid_cycle_entry order st)
    by (eapply is_valid_cycle_entry_reachable_closed; eassumption).
  pose proof (sum_csquared_valid_entry_bound st Hvalid_st) as Hbnd.
  rewrite Hts in Hbnd. exact Hbnd.
Qed.

(* === Main theorem === *)

(** Φ_A is bounded by 2·S0 throughout the cycle.

    Proof sketch (by induction on [reachable_in_cycle]):
    - Base [reach_self]: clean genesis, Φ_A = 0 < 2·S0.
    - Step [reach_tick]: assuming Φ_A(st) < 2·S0, prove Φ_A(st') < 2·S0
      where tick st = Some (w, st').

    Proof outline (Option B, closed 2026-05-23):
    - Σc² is globally bounded by 4·S0² on reachable states
      ([sum_csquared_reachable_bound], modulo [sigma_csq_sublevel_set]
      Section Hypothesis).
    - max_c² ≤ Σc² ≤ 4·S0² + max_c ≥ 0 ⟹ max_c ≤ 2·S0.
    - min_c² ≤ Σc² ≤ 4·S0² + min_c ≤ 0 ⟹ min_c ≥ −2·S0.
    - phi_a = max_c − min_c ≤ 4·S0.

    Constant loosened from the original credit-bound chain's 2·S0
    (which used the W1-narrowed (α, α) combinatorial Hypothesis) to
    4·S0 (Option B's path via the per-tick Σc² sub-level-set
    Hypothesis).  The trade-off is documented in
    [project-swrr-phia-session]. *)
Theorem phi_a_bound :
  forall st_entry st,
    is_valid_cycle_entry order st_entry ->
    reachable_in_cycle order st_entry st ->
    phi_a st <= 4 * total_stake st_entry.
Proof.
  intros st_entry st Hvalid Hreach.
  pose proof (sum_csquared_reachable_bound _ _ Hvalid Hreach) as Hbnd.
  assert (Hvalid_st : is_valid_cycle_entry order st)
    by (eapply is_valid_cycle_entry_reachable_closed; eassumption).
  assert (Hwf : wf_state st) by (eapply is_valid_cycle_entry_wf; eassumption).
  assert (Hsum : sum_credits st = 0)
    by (eapply is_valid_cycle_entry_sum_credits_zero; eassumption).
  assert (Hne : st <> []) by (apply wf_state_nonempty; exact Hwf).
  pose proof (max_c_squared_le_sum_csquared st Hne) as Hmax_sq.
  pose proof (min_c_squared_le_sum_csquared st Hne) as Hmin_sq.
  pose proof (max_c_ge_zero_when_sum_zero st Hne Hsum) as Hmax_nn.
  pose proof (min_c_le_zero_when_sum_zero st Hne Hsum) as Hmin_np.
  assert (Hwf_entry : wf_state st_entry)
    by (eapply is_valid_cycle_entry_wf; eassumption).
  destruct Hwf_entry as [_ [_ Hts_entry_pos]].
  destruct Hwf as [_ [_ Hts_pos]].
  assert (Hmax_sq_4S : max_c st * max_c st
                       <= 4 * total_stake st_entry * total_stake st_entry) by lia.
  assert (Hmin_sq_4S : min_c st * min_c st
                       <= 4 * total_stake st_entry * total_stake st_entry) by lia.
  assert (Hnorm : 2 * total_stake st_entry * (2 * total_stake st_entry)
                  = 4 * total_stake st_entry * total_stake st_entry) by ring.
  assert (Hmax_le : max_c st <= 2 * total_stake st_entry).
  { apply (Z.square_le_simpl_nonneg (max_c st) (2 * total_stake st_entry)).
    - lia.
    - rewrite Hnorm. exact Hmax_sq_4S. }
  assert (Hmin_ge : -2 * total_stake st_entry <= min_c st).
  { assert (Hneg : - min_c st <= 2 * total_stake st_entry).
    { apply (Z.square_le_simpl_nonneg (- min_c st) (2 * total_stake st_entry)).
      - lia.
      - rewrite Hnorm.
        assert (E : - min_c st * - min_c st = min_c st * min_c st) by ring.
        rewrite E. exact Hmin_sq_4S. }
    lia. }
  unfold phi_a. lia.
Qed.

(* === Consequence: credit_bound via the Σc² chain === *)

(** Direct proof of credit_bound from sum_csquared ≤ 4·S0² and
    c_d² ≤ Σc² for each d ∈ st.  Tightens the |c_d| ≤ 2·S0 bound
    directly without going through phi_a (which would give the
    looser 4·S0). *)
Theorem credit_bound_via_phi_a :
  forall st_entry st,
    is_valid_cycle_entry order st_entry ->
    reachable_in_cycle order st_entry st ->
    forall d, In d st ->
      -2 * total_stake st_entry <= d_credit d
      /\ d_credit d <= 2 * total_stake st_entry.
Proof.
  intros st_entry st Hvalid Hreach d Hin.
  pose proof (sum_csquared_reachable_bound _ _ Hvalid Hreach) as Hbnd.
  pose proof (c_squared_le_sum_csquared st d Hin) as Hc_sq.
  unfold c_squared in Hc_sq.
  assert (Hwf_entry : wf_state st_entry)
    by (eapply is_valid_cycle_entry_wf; eassumption).
  destruct Hwf_entry as [_ [_ Hts_entry_pos]].
  assert (Hcd_sq_4S : d_credit d * d_credit d
                      <= 4 * total_stake st_entry * total_stake st_entry) by lia.
  assert (Hnorm : 2 * total_stake st_entry * (2 * total_stake st_entry)
                  = 4 * total_stake st_entry * total_stake st_entry) by ring.
  split.
  - (* −2·S0 ≤ d_credit d, via −d_credit d ≤ 2·S0 *)
    assert (Hneg : - d_credit d <= 2 * total_stake st_entry).
    { apply (Z.square_le_simpl_nonneg (- d_credit d) (2 * total_stake st_entry)).
      - lia.
      - rewrite Hnorm.
        assert (E : - d_credit d * - d_credit d = d_credit d * d_credit d) by ring.
        rewrite E. exact Hcd_sq_4S. }
    lia.
  - apply (Z.square_le_simpl_nonneg (d_credit d) (2 * total_stake st_entry)).
    + lia.
    + rewrite Hnorm. exact Hcd_sq_4S.
Qed.

(* === Consequence: P1 with bound K = 4 via Σc² ===

   With |c_d| ≤ 2·S0 for every reachable state, |c_e(entry) − c_R(R)| ≤
   4·S0 (twice 2·S0), and the same Nemkovych decomposition that drives
   SwrrSpec's [P1_proportionality] gives:

     |Selected_i · S − R · s_i|  ≤  4 · S

   Looser than SwrrSpec's original K=2 (which relies on the W1-narrowed
   (α, α) Hypothesis via [credit_bound] and gives |c_d| < S0).  The
   factor-2 looseness flows directly from |c_d| ≤ 2·S0 (Option B) vs
   |c_d| < S0 (original). *)

Theorem P1_proportionality_via_phi_a :
  forall st_entry,
  is_valid_cycle_entry order st_entry ->
  forall i,
  In i (map d_id st_entry) ->
  Z.abs (count_selected (selected_of R order st_entry) i * total_stake st_entry
         - R * lookup_stake st_entry i)
    <= 4 * total_stake st_entry.
Proof.
  intros st_entry Hentry i Hi.
  assert (Hwf : wf_state st_entry)
    by (eapply is_valid_cycle_entry_wf; eassumption).
  pose proof R_pos as HR_pos.
  apply in_map_iff in Hi.
  destruct Hi as [d_e [Hd_e_id Hd_e_in]].
  rewrite (lookup_stake_eq _ _ _ Hwf Hd_e_in Hd_e_id).
  rewrite (selected_of_winners_at _ _ _ Hwf).
  unfold count_selected.
  pose proof (nemkovych_structural_relation order (Z.to_nat R) st_entry i Hwf) as Hnem.
  assert (HnR : Z.of_nat (Z.to_nat R) = R) by (rewrite Z2Nat.id; lia).
  rewrite HnR in Hnem.
  rewrite (lookup_credit_eq _ _ _ Hwf Hd_e_in Hd_e_id) in Hnem.
  rewrite (lookup_stake_eq _ _ _ Hwf Hd_e_in Hd_e_id) in Hnem.
  set (st_R := state_at_step order (Z.to_nat R) st_entry) in *.
  assert (Hwf_R : wf_state st_R)
    by (apply state_at_step_preserves_wf; auto).
  assert (Hi_in_R : In i (map d_id st_R)).
  { unfold st_R. rewrite state_at_step_preserves_d_ids; auto.
    apply in_map_iff. exists d_e; split; auto. }
  apply in_map_iff in Hi_in_R.
  destruct Hi_in_R as [d_R [Hd_R_id Hd_R_in]].
  rewrite (lookup_credit_eq _ _ _ Hwf_R Hd_R_in Hd_R_id) in Hnem.
  pose proof (credit_bound_via_phi_a _ _ Hentry (reach_self _ _) _ Hd_e_in)
    as Hb_entry.
  pose proof (state_at_step_reachable_in_cycle order (Z.to_nat R) st_entry Hwf)
    as Hreach_R.
  fold st_R in Hreach_R.
  pose proof (credit_bound_via_phi_a _ _ Hentry Hreach_R _ Hd_R_in) as Hb_R.
  destruct Hb_entry as [Hde_lo Hde_hi].
  destruct Hb_R as [HdR_lo HdR_hi].
  apply Z.abs_le; split; lia.
Qed.

(* =========================================================================
   § B ≤ 0 reachable-state programme — infrastructure (Helpers 1+2).

   Goal.  Close [sigma_csq_sublevel_set] by proving a structural
   reachable-state Lemma about the cross-term B = [sum_cross_cs].
   Per the project's investigation (see project_swrr_phia_session.md
   §P3 investigation), the obstruction to pure-algebraic closure
   reduces precisely to the conditional anti-correlation claim:

       In reachable states with high Σc², B ≤ 0.

   The two Hypotheses [sigma_csq_sublevel_set] (this file) and the
   prior [alpha_alpha_caseA_combinatorial_narrow] (SwrrSpec.v; retired
   2026-05-24 cont. 41 in favor of the uniform-D [credit_bound]
   Section Hypothesis — see DIVERGENCE_FINDINGS.md §F-02 History) are
   mathematically equivalent — both capture the same win-count
   integrality content.  But the B-form is structurally simpler to
   reason about and was the natural target for Lyapunov / amortized /
   probabilistic techniques at the time this comment was written.

   Helpers established below:

     H1.  [tick_sum_cross_cs_delta]
            Per-tick algebra: B(st') = B(st) + Σs² − S0·s_w.
            Axiom-free.  ~40 LoC.

     H2.  [sum_cross_cs_nemkovych]  (STATED, proof deferred)
            Nemkovych form from clean genesis:
              B(state_at_step n st_entry) = n·Σs² − S0·W(n)
            where W(n) = stake-weighted total wins.
            Reduces B ≤ 0 ⟺ W ≥ W_expected (a one-sided P1-style claim).

   Closure target (for future work — RESEARCH-GRADE):

     Lemma sum_cross_cs_nonpos_high_csq :
       forall st_entry st,
         is_valid_cycle_entry order st_entry ->
         clean_genesis_at st_entry ->
         reachable_in_cycle order st_entry st ->
         2 * sum_csquared st >= total_stake st_entry * total_stake st_entry ->
         sum_cross_cs st <= 0.

   Algebraic derivation from the closure target to [sigma_csq_sublevel_set]
   (axiom-free modulo the target):

     Δ(Σc²) = 2·B + Σs² − 2·S0·(c_w + s_w) + S0²        [sum_csquared_post_tick_decomp]
            ≤ 0  + Σs² − 2·S0·(c_w + s_w) + S0²         [target: B ≤ 0]
            ≤ Σs² − 2·S0·(S0/2 + Σs²/(2·S0)) + S0²      [needs c_w+s_w ≥ S0/2+Σs²/(2·S0)]
            = 0                                          [arithmetic]

   The remaining gap (winner CIed-credit floor ≥ S0/2 + Σs²/(2·S0))
   is approximately 2·S0/3 under max_stake_third (Σs² ≤ S0²/3).
   Current floors: winner-pos gives 0; max-CIed gives S0/D.  For D = 2
   we get S0/2, just shy; for D ≥ 3 the gap remains.  Closure of the
   complete chain requires either B ≤ 0 with an additional concentration
   floor, or a stronger B bound (e.g., 2·B ≤ −Σs²) that collapses the
   floor requirement to S0/2 (achievable for D = 2). *)

(** H1.a — B after credit_increment: cross-term gains Σs².
    Algebra: Σ (c_d + s_d)·s_d = Σ c_d·s_d + Σ s_d². *)
Lemma sum_cross_cs_credit_increment : forall st,
  sum_cross_cs (credit_increment st)
    = sum_cross_cs st + sum_sq_stakes st.
Proof.
  induction st as [|d rest IH].
  - reflexivity.
  - unfold credit_increment. cbn [map].
    fold (credit_increment rest).
    rewrite sum_cross_cs_cons. cbn [d_credit d_stake].
    rewrite IH.
    rewrite sum_cross_cs_cons, sum_sq_stakes_cons.
    ring.
Qed.

(** H1.b — B after deducting S0 from winner: drops by S0·s_w.
    Only credit changes; stake unchanged.  Mirrors
    [sum_csquared_deduct_winner]. *)
Lemma sum_cross_cs_deduct_winner :
  forall (l : list delegate_state) (winner : delegate) (S0 : Z)
         (d_w : delegate_state),
  NoDup (map d_id l) ->
  In d_w l ->
  d_id d_w = winner ->
  sum_cross_cs (map (fun d => if Nat.eqb (d_id d) winner
                              then mkDelegateState (d_id d) (d_stake d) (d_credit d - S0)
                              else d) l)
  = sum_cross_cs l - S0 * d_stake d_w.
Proof.
  induction l as [|d rest IH]; intros winner S0 d_w Hnd Hin Hid; cbn in Hin.
  - exfalso. exact Hin.
  - cbn in Hnd. apply NoDup_cons_iff in Hnd.
    destruct Hnd as [Hnotin Hnd_rest].
    destruct Hin as [Heq|Hin].
    + (* d = d_w: head case. *)
      assert (Hdid_eq : Nat.eqb (d_id d) winner = true).
      { rewrite Nat.eqb_eq. rewrite <- Hid. rewrite Heq. reflexivity. }
      cbn [map]. rewrite Hdid_eq.
      assert (Hnotin' : ~ In winner (map d_id rest)).
      { rewrite <- Hid. rewrite <- Heq. exact Hnotin. }
      rewrite (map_deduct_no_winner rest winner S0 Hnotin').
      rewrite !sum_cross_cs_cons. cbn [d_credit d_stake]. rewrite Heq. lia.
    + (* d_w ∈ rest: recursive. *)
      assert (Hdid_neq : Nat.eqb (d_id d) winner = false).
      { apply Nat.eqb_neq. intros He.
        apply Hnotin. rewrite He. rewrite <- Hid.
        apply in_map. exact Hin. }
      cbn [map]. rewrite Hdid_neq.
      rewrite !sum_cross_cs_cons.
      rewrite (IH winner S0 d_w Hnd_rest Hin Hid). lia.
Qed.

(** H1 (main) — Per-tick B update: B(st') = B(st) + Σs² − S0·s_w
    where d_w is the unique delegate in [st] winning the tick.
    Axiom-free.  Composes [sum_cross_cs_credit_increment] and
    [sum_cross_cs_deduct_winner]; matches [sum_csquared_post_tick_decomp]'s
    structure. *)
Lemma tick_sum_cross_cs_delta : forall st w st',
  wf_state st ->
  tick order st = Some (w, st') ->
  exists d_w, In d_w st /\ d_id d_w = w /\
    sum_cross_cs st' = sum_cross_cs st + sum_sq_stakes st
                       - total_stake st * d_stake d_w.
Proof.
  intros st w st' Hwf Htick.
  unfold tick in Htick.
  destruct (pick_winner order (credit_increment st)) as [winner|] eqn:Hpw;
    [|discriminate].
  pose proof (pick_winner_in_ids _ _ _ Hpw) as Hwin_in_inc.
  rewrite credit_increment_d_ids in Hwin_in_inc.
  apply in_map_iff in Hwin_in_inc.
  destruct Hwin_in_inc as [d_w_orig [Hd_w_orig_id Hd_w_orig_in]].
  injection Htick as <- <-.
  exists d_w_orig.
  split; [exact Hd_w_orig_in|].
  split; [exact Hd_w_orig_id|].
  set (d_w_inc := mkDelegateState (d_id d_w_orig) (d_stake d_w_orig)
                                  (d_credit d_w_orig + d_stake d_w_orig)).
  assert (Hd_w_inc_in : In d_w_inc (credit_increment st)).
  { unfold d_w_inc, credit_increment. apply in_map_iff.
    exists d_w_orig. split; [reflexivity|exact Hd_w_orig_in]. }
  assert (Hd_w_inc_id : d_id d_w_inc = winner)
    by (unfold d_w_inc; cbn; exact Hd_w_orig_id).
  destruct Hwf as [_ [Hnd _]].
  assert (Hnd_inc : NoDup (map d_id (credit_increment st)))
    by (rewrite credit_increment_d_ids; exact Hnd).
  set (S0 := total_stake (credit_increment st)).
  pose proof (sum_cross_cs_deduct_winner (credit_increment st) winner S0 d_w_inc
                Hnd_inc Hd_w_inc_in Hd_w_inc_id) as Hdeduct.
  unfold d_w_inc in Hdeduct. cbn [d_stake] in Hdeduct.
  rewrite Hdeduct.
  rewrite sum_cross_cs_credit_increment.
  pose proof (credit_increment_total_stake st) as Hci_ts.
  unfold S0. rewrite Hci_ts.
  ring.
Qed.

(** H2.a — Σ s² unchanged by credit_increment (stakes not modified). *)
Lemma sum_sq_stakes_credit_increment : forall st,
  sum_sq_stakes (credit_increment st) = sum_sq_stakes st.
Proof.
  induction st as [|d rest IH].
  - reflexivity.
  - unfold credit_increment. cbn [map].
    fold (credit_increment rest).
    rewrite !sum_sq_stakes_cons. cbn [d_stake]. lia.
Qed.

(** H2.b — Σ s² unchanged by winner-deduction (only credit changes; stake
    on the winner mkDelegateState matches its original d_stake). *)
Lemma sum_sq_stakes_deduct_winner :
  forall (l : list delegate_state) (winner : delegate) (S0 : Z),
  sum_sq_stakes (map (fun d => if Nat.eqb (d_id d) winner
                               then mkDelegateState (d_id d) (d_stake d) (d_credit d - S0)
                               else d) l)
  = sum_sq_stakes l.
Proof.
  induction l as [|d rest IH]; intros winner S0; cbn [map].
  - reflexivity.
  - rewrite !sum_sq_stakes_cons.
    destruct (Nat.eqb (d_id d) winner); cbn [d_stake]; rewrite IH; lia.
Qed.

(** H2.c — Σ s² preserved across a tick. *)
Lemma tick_preserves_sum_sq_stakes : forall st w st',
  tick order st = Some (w, st') ->
  sum_sq_stakes st' = sum_sq_stakes st.
Proof.
  intros st w st' Htick. unfold tick in Htick.
  destruct (pick_winner order (credit_increment st)) as [winner|];
    [|discriminate].
  injection Htick as <- <-.
  rewrite sum_sq_stakes_deduct_winner.
  apply sum_sq_stakes_credit_increment.
Qed.

(** H2.d — Σ s² preserved across n ticks (= state_at_step). *)
Lemma state_at_step_preserves_sum_sq_stakes : forall n st,
  wf_state st ->
  sum_sq_stakes (state_at_step order n st) = sum_sq_stakes st.
Proof.
  induction n as [|k IH]; intros st Hwf; [reflexivity|].
  cbn [state_at_step].
  destruct (tick order st) as [[w st']|] eqn:Htick.
  - assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
    rewrite (IH st' Hwf').
    eapply tick_preserves_sum_sq_stakes; eauto.
  - exfalso. destruct (tick_some_on_wf order _ Hwf) as [w' [st'' Hsome]].
    rewrite Htick in Hsome. discriminate.
Qed.

(** H2.e — Clean-genesis: B = 0 when all credits are 0. *)
Lemma sum_cross_cs_clean_genesis : forall st,
  (forall d, In d st -> d_credit d = 0) ->
  sum_cross_cs st = 0.
Proof.
  induction st as [|d rest IH]; intros Hclean; [reflexivity|].
  rewrite sum_cross_cs_cons.
  rewrite (Hclean d (or_introl eq_refl)).
  rewrite IH; [lia|].
  intros d' Hd'. apply Hclean. right. exact Hd'.
Qed.

(** Stake-weighted total wins after n ticks starting at [st].  Recursion
    matches [state_at_step]'s leftmost-tick form: at each step, add the
    winner's stake (looked up in the current state, which is preserved by
    tick) and recurse on the post-tick state. *)
Fixpoint stake_weighted_wins (n : nat) (st : state) : Z :=
  match n with
  | O => 0
  | S k =>
      match tick order st with
      | None => 0
      | Some (w, st') => lookup_stake st w + stake_weighted_wins k st'
      end
  end.

(** H2 (general) — B at state_at_step n decomposes algebraically as the
    entry's B plus n·Σs² minus S0·(stake-weighted wins).  Axiom-free.
    Strengthened induction over arbitrary [st] (not just clean genesis)
    so the per-step recursion threads through the post-tick state cleanly. *)
Lemma sum_cross_cs_state_at_step_general : forall n st,
  wf_state st ->
  sum_cross_cs (state_at_step order n st)
  = sum_cross_cs st
    + Z.of_nat n * sum_sq_stakes st
    - total_stake st * stake_weighted_wins n st.
Proof.
  induction n as [|k IH]; intros st Hwf.
  - cbn [state_at_step stake_weighted_wins]. lia.
  - cbn [state_at_step stake_weighted_wins].
    destruct (tick order st) as [[w st']|] eqn:Htick.
    + assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
      pose proof (IH st' Hwf') as IHst'.
      pose proof (tick_sum_cross_cs_delta st w st' Hwf Htick) as
        [d_w [Hd_w_in [Hd_w_id Hb_step]]].
      pose proof (tick_preserves_sum_sq_stakes _ _ _ Htick) as Hsq_pres.
      pose proof (tick_preserves_total_stake _ _ _ _ Htick) as Hts_pres.
      pose proof (lookup_stake_eq st w d_w Hwf Hd_w_in Hd_w_id) as Hlk_eq.
      rewrite IHst'.
      rewrite Hb_step, Hsq_pres, Hts_pres, Hlk_eq.
      rewrite Nat2Z.inj_succ. lia.
    + exfalso. destruct (tick_some_on_wf order _ Hwf) as [w' [st'' Hsome]].
      rewrite Htick in Hsome. discriminate.
Qed.

(** H2 (clean-genesis specialization) — Nemkovych form of B from clean
    genesis: B(state_at_step n) = n·Σs² − S0·W(n) where W = stake-weighted
    wins.  This is the unblocker for the B ≤ 0 closure programme:
    B ≤ 0 ⟺ W(n) ≥ n·Σs²/S0, i.e., a stake-weighted lower bound on
    total wins.  Equivalent to Σ s_d · δ_d ≥ 0 where δ_d = k_d(n) − n·s_d/S0. *)
Lemma sum_cross_cs_nemkovych : forall st_entry n,
  wf_state st_entry ->
  (forall d, In d st_entry -> d_credit d = 0) ->
  sum_cross_cs (state_at_step order n st_entry)
  = Z.of_nat n * sum_sq_stakes st_entry
    - total_stake st_entry * stake_weighted_wins n st_entry.
(* Closure-path recap.  Helpers H1+H2 above provide the algebraic
   infrastructure to attack [sigma_csq_sublevel_set] via the structural
   reachable-state claim [sum_cross_cs_nonpos_high_csq].  The remaining
   research-grade content is the proof of that claim — a one-sided
   directional version of P1 (stake-weighted total wins ≥ stake-weighted
   expected), equivalently `Σ s_d · δ_d ≥ 0` on reachable states.  Two
   proof strategies sketched in project_swrr_phia_session.md §B ≤ 0
   sketch:

     (A) Stake-weighted P1: prove `W(n) ≥ n·Σs²/S0` directly from the
         credit_bound + Nemkovych chain via a directional refinement
         of the existing |c_d| < S0 bound.

     (B) Joint induction on (Σc², B): per-tick subcase analysis on
         winner stake vs Σs²/S0.  The case where a low-stake delegate
         wins despite high Σc² is the load-bearing structural claim
         (anti-concentration ⟹ Σc² drops).

   Once [sum_cross_cs_nonpos_high_csq] is in hand, [sigma_csq_sublevel_set]
   closes via [sum_csquared_post_tick_decomp] + the winner CIed-credit
   floor S0/2 + Σs²/(2·S0) (under [max_stake_third_bound]).  See the
   intro comment of this section for the full algebraic derivation. *)

Proof.
  intros st_entry n Hwf Hclean.
  rewrite (sum_cross_cs_state_at_step_general n st_entry Hwf).
  rewrite (sum_cross_cs_clean_genesis st_entry Hclean). lia.
Qed.

(** =========================================================================
    § Per-delegate infrastructure on [stake_weighted_wins]

    Pure axiom-free helpers connecting [stake_weighted_wins] (a Fixpoint
    over n ticks) with per-delegate win counts via
    [count_occ ... (winners_at order n st) i].  Stands on its own;
    consumers can name k_d(n) explicitly, thread per-delegate Nemkovych
    under clean genesis, and rewrite [stake_weighted_wins] into the
    natural "sum over winners of looked-up stake" form.

    History.  These helpers were originally introduced as scaffolding
    for a cumulative "stake-weighted P1" Hypothesis stating
    S0 · W(n) ≥ n · Σs² on every reachable state from clean genesis.
    That Hypothesis was empirically REFUTED in a 2026-05-23 adversarial
    sweep (10783 violations across distinct-stake compositions in
    S0 ∈ [3, 30], D ∈ [2, 6]; minimal counterexample S0=15,
    s=(1,2,3,4,5), n=4 under identity-order tiebreak, where W(4) = 14
    so S0·W(4) = 210 < 220 = n·Σs²).  The structural fact about B is a
    MAGNITUDE bound (|B| ≤ √2·S0² by Cauchy–Schwarz on the existing
    Σc² ≤ 2·S0² empirical bound), not a directional one — the
    cumulative inequality oscillates around 0 with transient deficits.
    See [experiments/a2_sweep/stake_weighted_p1_screen.ml] for the
    screening harness.

    The helpers themselves are axiom-free and stand on their own merit;
    future consumers (cycle-level rephrasings, asymptotic statements,
    alternative Lyapunov candidates) can reuse them.
    ========================================================================= *)

(** A1.1 — Per-delegate win count.  Sugar for
    [count_occ Nat.eq_dec (winners_at order n st) i], lifted to Z so that
    stake-weighted sums type-check uniformly with the existing [Z]-valued
    [stake_weighted_wins]. *)
Definition win_count (n : nat) (st : state) (i : delegate) : Z :=
  Z.of_nat (count_occ Nat.eq_dec (winners_at order n st) i).

Lemma win_count_nonneg : forall n st i,
  0 <= win_count n st i.
Proof. intros. unfold win_count. lia. Qed.

(** A1.2 — [lookup_stake] is invariant across n ticks (each tick preserves
    every delegate's stake; iterate). *)
Lemma lookup_stake_state_at_step : forall n st i,
  wf_state st ->
  lookup_stake (state_at_step order n st) i = lookup_stake st i.
Proof.
  induction n as [|k IH]; intros st i Hwf; [reflexivity|].
  cbn [state_at_step].
  destruct (tick order st) as [[w st']|] eqn:Htick.
  - assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
    rewrite (IH st' i Hwf').
    eapply lookup_stake_tick; eauto.
  - exfalso. destruct (tick_some_on_wf order _ Hwf) as [w' [st'' Hsome]].
    rewrite Htick in Hsome. discriminate.
Qed.

(** A1.3 — Per-delegate credit-evolution under clean genesis.  Specialises
    [nemkovych_structural_relation] using c_d(entry) = 0; rewrites
    lookups in terms of the entry record's fields.  Closed-form:

        c_d(state_at_step n st_entry) = n · s_d − k_d(n) · S0

    where k_d(n) = [win_count n st_entry (d_id d)] and S0 = total_stake. *)
Lemma lookup_credit_state_at_step_clean :
  forall n st_entry d,
  wf_state st_entry ->
  In d st_entry ->
  (forall d', In d' st_entry -> d_credit d' = 0) ->
  lookup_credit (state_at_step order n st_entry) (d_id d)
  = Z.of_nat n * d_stake d
    - win_count n st_entry (d_id d) * total_stake st_entry.
Proof.
  intros n st_entry d Hwf Hin Hclean.
  pose proof (nemkovych_structural_relation order n st_entry (d_id d) Hwf) as Hnem.
  rewrite (lookup_credit_eq _ _ _ Hwf Hin eq_refl) in Hnem.
  rewrite (lookup_stake_eq _ _ _ Hwf Hin eq_refl) in Hnem.
  rewrite (Hclean d Hin) in Hnem.
  unfold win_count. lia.
Qed.

(** A1.4 — Pointwise extensionality for stake-weighted folds: if two
    states agree on [lookup_stake] everywhere, the fold over any winners
    list is the same.  Used to thread [lookup_stake_tick] through the
    inductive step of [stake_weighted_wins_via_lookup]. *)
Lemma fold_right_lookup_stake_ext : forall (ws : list delegate) (st1 st2 : state),
  (forall i, lookup_stake st1 i = lookup_stake st2 i) ->
  fold_right (fun w acc => lookup_stake st1 w + acc) 0 ws
  = fold_right (fun w acc => lookup_stake st2 w + acc) 0 ws.
Proof.
  induction ws as [|w rest IH]; intros st1 st2 Hext; [reflexivity|].
  cbn [fold_right]. rewrite (Hext w). f_equal. apply IH; auto.
Qed.

(** A1.5 — [stake_weighted_wins] coincides with the natural "sum over
    winners of looked-up stake (in the entry state)" form.

    The Fixpoint definition threads stake-lookups through the per-tick
    successor state ([lookup_stake st w + stake_weighted_wins k st']);
    this lemma absorbs that into the cleaner closed form

        W(n) = Σ_{w ∈ winners_at n st_entry} lookup_stake st_entry w

    using [lookup_stake_tick] to make the looked-up state immaterial. *)
Lemma stake_weighted_wins_via_lookup : forall n st,
  wf_state st ->
  stake_weighted_wins n st
  = fold_right (fun w acc => lookup_stake st w + acc) 0 (winners_at order n st).
Proof.
  induction n as [|k IH]; intros st Hwf; [reflexivity|].
  cbn [stake_weighted_wins winners_at].
  destruct (tick order st) as [[w st']|] eqn:Htick.
  - assert (Hwf' : wf_state st') by (eapply tick_preserves_wf; eauto).
    assert (Hrec : stake_weighted_wins k st'
                   = fold_right (fun w' acc => lookup_stake st w' + acc)
                                0 (winners_at order k st')).
    { rewrite (IH st' Hwf').
      apply fold_right_lookup_stake_ext.
      intros i. eapply lookup_stake_tick; eauto. }
    cbn [fold_right]. lia.
  - exfalso. destruct (tick_some_on_wf order _ Hwf) as [w' [st'' Hsome]].
    rewrite Htick in Hsome. discriminate.
Qed.

End PhiABound.
