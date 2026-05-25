(** CLSTSpec — Abstract specification of Canonical LST (sTEZ), §2 of the whitepaper.

    System-level state machine: (L_t, S_t, F_t, E_t).
    Transitions are stated as inductive relations (not functions).
    Helper functions mint_tokens and token_to_tez use integer floor division;
    rate-preservation holds up to a bounded rounding error (Option A).

    FA2.1 transfer is modelled as a relation that leaves (L,S,F,E) unchanged.
*)

From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   Shared ledger helpers
   Used for both the frozen map in CLSTSpec and the token ledger in CLSTModel.
   ========================================================================= *)

Definition address := Z.
Definition ledger  := list (address * Z).

Fixpoint ledger_get (l : ledger) (a : address) : Z :=
  match l with
  | []          => 0
  | (k, v) :: t => if Z.eqb k a then v else ledger_get t a
  end.

Definition ledger_set (l : ledger) (a : address) (v : Z) : ledger :=
  (a, v) :: filter (fun p => negb (Z.eqb (fst p) a)) l.

Lemma ledger_get_set_same : forall l a v,
    ledger_get (ledger_set l a v) a = v.
Proof.
  intros l a v. unfold ledger_set. simpl. rewrite Z.eqb_refl. reflexivity.
Qed.

Lemma ledger_get_set_other : forall l a b v,
    a <> b ->
    ledger_get (ledger_set l a v) b = ledger_get l b.
Proof.
  intros l a b v Hab.
  assert (Hne : Z.eqb a b = false) by (apply Z.eqb_neq; exact Hab).
  unfold ledger_set. simpl. rewrite Hne.
  induction l as [| [k w] t IH].
  - reflexivity.
  - simpl. destruct (Z.eqb k a) eqn:Hka.
    + apply Z.eqb_eq in Hka. subst. simpl. rewrite Hne. exact IH.
    + simpl. destruct (Z.eqb k b); [reflexivity | exact IH].
Qed.

Lemma ledger_set_twice : forall l a v1 v2,
    ledger_set (ledger_set l a v1) a v2 = ledger_set l a v2.
Proof.
  intros l a v1 v2. unfold ledger_set. simpl. rewrite Z.eqb_refl. simpl.
  f_equal.
  induction l as [| [k w] t IH].
  - reflexivity.
  - simpl. destruct (Z.eqb k a) eqn:Hka.
    + simpl. exact IH.
    + simpl. rewrite Hka. simpl. f_equal. exact IH.
Qed.

Definition ledger_sum (l : ledger) : Z :=
  fold_right (fun p acc => snd p + acc) 0 l.

Lemma ledger_get_notin_zero : forall l a,
    ~ In a (map fst l) -> ledger_get l a = 0.
Proof.
  intros l a Hni.
  induction l as [| [k v] t IH].
  - reflexivity.
  - simpl in Hni.
    assert (Hka : k <> a) by (intro Heq; apply Hni; left; exact Heq).
    assert (Hnt : ~ In a (map fst t)) by (intro Hin; apply Hni; right; exact Hin).
    simpl. apply Z.eqb_neq in Hka. rewrite Hka. apply IH. exact Hnt.
Qed.

Lemma ledger_sum_filter_remove : forall l a,
    NoDup (map fst l) ->
    ledger_sum (filter (fun p => negb (Z.eqb (fst p) a)) l) =
    ledger_sum l - ledger_get l a.
Proof.
  intros l a Hnd.
  induction l as [| [k v] t IH].
  - simpl. ring.
  - simpl in Hnd. inversion Hnd as [| ? ? Hni Hnd']. subst.
    simpl. destruct (Z.eqb k a) eqn:Hka.
    + apply Z.eqb_eq in Hka. subst. simpl.
      rewrite (IH Hnd').
      assert (H0 : ledger_get t a = 0)
        by (apply ledger_get_notin_zero; exact Hni).
      rewrite H0. ring.
    + simpl. rewrite (IH Hnd'). ring.
Qed.

Lemma ledger_sum_set_update : forall l a v_new,
    NoDup (map fst l) ->
    ledger_sum (ledger_set l a v_new) = ledger_sum l - ledger_get l a + v_new.
Proof.
  intros l a v_new Hnd.
  unfold ledger_set. simpl.
  rewrite ledger_sum_filter_remove; [ring | exact Hnd].
Qed.

Lemma NoDup_map_fst_filter : forall (l : ledger) (f : address * Z -> bool),
    NoDup (map fst l) ->
    NoDup (map fst (filter f l)).
Proof.
  intros l f Hnd.
  induction l as [| [k v] t IH].
  - simpl. constructor.
  - simpl in Hnd. inversion Hnd as [| ? ? Hni Hnd']. subst.
    simpl. destruct (f (k, v)) eqn:Hf.
    + simpl. constructor.
      * intro Hin. apply in_map_iff in Hin.
        destruct Hin as [[k' v'] [Heq Hin']]. simpl in Heq. subst.
        apply filter_In in Hin'. destruct Hin' as [Hin' _].
        apply Hni. apply in_map_iff. exists (k, v'). auto.
      * apply IH. exact Hnd'.
    + apply IH. exact Hnd'.
Qed.

Lemma NoDup_ledger_set : forall l a v,
    NoDup (map fst l) ->
    NoDup (map fst (ledger_set l a v)).
Proof.
  intros l a v Hnd. unfold ledger_set. simpl. constructor.
  - intro Hin. apply in_map_iff in Hin.
    destruct Hin as [[k w] [Heq Hin']]. simpl in Heq. subst.
    apply filter_In in Hin'. destruct Hin' as [_ Hna].
    simpl in Hna. rewrite Z.eqb_refl in Hna. discriminate.
  - apply NoDup_map_fst_filter. exact Hnd.
Qed.

Definition nonneg_ledger (l : ledger) : Prop :=
  forall k v, In (k, v) l -> 0 <= v.

Lemma nonneg_ledger_set : forall l a v_new,
    nonneg_ledger l -> 0 <= v_new -> nonneg_ledger (ledger_set l a v_new).
Proof.
  intros l a v_new Hnn Hv k w Hin.
  unfold ledger_set in Hin. simpl in Hin.
  destruct Hin as [Heq | Hin'].
  - injection Heq as H1 H2. subst. exact Hv.
  - apply filter_In in Hin'. exact (Hnn k w (proj1 Hin')).
Qed.

Lemma ledger_get_nonneg : forall l a,
    nonneg_ledger l -> 0 <= ledger_get l a.
Proof.
  intros l a Hnn.
  induction l as [| [k v] t IH].
  - simpl. lia.
  - simpl. destruct (Z.eqb k a) eqn:Hka.
    + apply Z.eqb_eq in Hka. subst. apply (Hnn a v). simpl. left. reflexivity.
    + apply IH. intros b w Hin. apply (Hnn b w). simpl. right. exact Hin.
Qed.

Lemma ledger_sum_nonneg : forall l,
    nonneg_ledger l -> 0 <= ledger_sum l.
Proof.
  intros l Hnn.
  induction l as [| [k v] t IH].
  - simpl. lia.
  - simpl.
    assert (Hv : 0 <= v) by (apply (Hnn k v); simpl; left; reflexivity).
    assert (Ht : 0 <= ledger_sum t).
    { apply IH. intros a w Hin. apply (Hnn a w). simpl. right. exact Hin. }
    lia.
Qed.

(** ledger_get l a ≤ ledger_sum l when the ledger is non-negative. *)
Lemma ledger_get_le_sum : forall l a,
    nonneg_ledger l ->
    ledger_get l a <= ledger_sum l.
Proof.
  intros l a Hnn.
  induction l as [| [k v] t IH].
  - simpl. lia.
  - simpl. destruct (Z.eqb k a) eqn:Hka.
    + apply Z.eqb_eq in Hka. subst.
      assert (Ht : 0 <= ledger_sum t).
      { apply ledger_sum_nonneg.
        intros b w Hin. apply (Hnn b w). simpl. right. exact Hin. }
      lia.
    + assert (Hv : 0 <= v) by (apply (Hnn k v); simpl; left; reflexivity).
      assert (Ht : ledger_get t a <= ledger_sum t).
      { apply IH. intros b w Hin. apply (Hnn b w). simpl. right. exact Hin. }
      lia.
Qed.

(* =========================================================================
   §2.1  Exchange-rate helper functions
   ========================================================================= *)

(** Tokens minted for [delta] tez at staking [L] and supply [S].
    - Boot / empty-supply (L = 0 or S = 0): 1:1 rate.
    - Normal (L > 0, S > 0): floor(delta * S / L).
    Matches [exchange_rate_from_storage] in clst_contract_storage.ml, which
    sets rate=1 when either the tez pool or the token supply is zero. *)
Definition mint_tokens (L S delta : Z) : Z :=
  if (L =? 0) || (S =? 0) then delta
  else delta * S / L.

(** Tez value of [u] sTEZ tokens at staking [L] and supply [S].
    - Empty supply (S = 0): 1:1 fallback.
    - Normal (S > 0): floor(u * L / S). *)
Definition token_to_tez (L S u : Z) : Z :=
  if S =? 0 then u
  else u * L / S.

(** Per-bucket slash: reduce frozen amount [v] by fraction p/L. *)
Definition slash_bucket (v L p : Z) : Z :=
  if L =? 0 then v
  else v * (L - p) / L.

(** Apply proportional slash to every frozen bucket. *)
Definition slash_frozen (f : ledger) (L p : Z) : ledger :=
  map (fun '(c, v) => (c, slash_bucket v L p)) f.

(* =========================================================================
   §2.1  Abstract system state
   ========================================================================= *)

(** The four system-level scalars from the whitepaper.
    No per-user ledger: the spec tracks system aggregates only. *)
Record spec_state := {
  sp_staking     : Z;   (** L_t: total tez in aggregated stake *)
  sp_supply      : Z;   (** S_t: total sTEZ token supply       *)
  sp_frozen      : ledger;  (** F_t: cycle → frozen tez        *)
  sp_finalizable : Z;   (** E_t: available for withdrawal      *)
}.

(** Well-formedness of a spec state: non-negativity of all four scalars.
    (The zero-supply floor S=0→L=0 is not preserved by reward, so it is
    omitted here; it holds for deposit/slash/finalize via separate lemmas.) *)
Definition spec_wf (s : spec_state) : Prop :=
  0 <= s.(sp_staking) /\
  0 <= s.(sp_supply) /\
  0 <= s.(sp_finalizable) /\
  nonneg_ledger s.(sp_frozen).

(** The empty spec state. *)
Definition empty_spec : spec_state :=
  {| sp_staking := 0; sp_supply := 0; sp_frozen := []; sp_finalizable := 0 |}.

Lemma spec_wf_empty : spec_wf empty_spec.
Proof.
  unfold spec_wf, empty_spec; simpl.
  refine (conj _ (conj _ (conj _ _))).
  - lia.
  - lia.
  - lia.
  - intros k v Hin. inversion Hin.
Qed.

(* =========================================================================
   §2.2  Deposit and Minting (relational)
   ========================================================================= *)

(** T1 Deposit: staker sends [delta] tez, receives [mint_tokens L S delta] sTEZ.
    Both L and S increase; the exchange rate R = L/S is preserved up to
    floor-division rounding (rate-preservation bounded error: §2.7, Option A). *)
Inductive spec_deposit (delta : Z) (s s' : spec_state) : Prop :=
  | SpecDeposit :
      0 <= delta ->
      sp_staking     s' = sp_staking     s + delta ->
      sp_supply      s' = sp_supply      s
                          + mint_tokens (sp_staking s) (sp_supply s) delta ->
      sp_frozen      s' = sp_frozen      s ->
      sp_finalizable s' = sp_finalizable s ->
      spec_deposit delta s s'.

(* =========================================================================
   §2.4  Reward Accrual (relational)
   ========================================================================= *)

(** T2 Reward: staking ledger grows, supply unchanged → exchange rate increases. *)
Inductive spec_reward (reward : Z) (s s' : spec_state) : Prop :=
  | SpecReward :
      0 <= reward ->
      sp_staking     s' = sp_staking     s + reward ->
      sp_supply      s' = sp_supply      s ->
      sp_frozen      s' = sp_frozen      s ->
      sp_finalizable s' = sp_finalizable s ->
      spec_reward reward s s'.

(* =========================================================================
   §2.5  Redemption and Settlement (relational)
   ========================================================================= *)

(** T3 Redeem: [u] sTEZ tokens burned; [v = token_to_tez L S u] tez frozen. *)
Inductive spec_redeem (u : Z) (cycle : Z) (s s' : spec_state) : Prop :=
  | SpecRedeem :
      0 <= u ->
      u <= sp_supply s ->
      let v := token_to_tez (sp_staking s) (sp_supply s) u in
      sp_staking     s' = sp_staking     s - v ->
      sp_supply      s' = sp_supply      s - u ->
      sp_frozen      s' = ledger_set (sp_frozen s) cycle
                            (ledger_get (sp_frozen s) cycle + v) ->
      sp_finalizable s' = sp_finalizable s ->
      spec_redeem u cycle s s'.

(** T4 Finalize: frozen bucket for [cycle] matures into finalizable. *)
Inductive spec_finalize (cycle : Z) (s s' : spec_state) : Prop :=
  | SpecFinalize :
      sp_staking     s' = sp_staking     s ->
      sp_supply      s' = sp_supply      s ->
      sp_frozen      s' = ledger_set (sp_frozen s) cycle 0 ->
      sp_finalizable s' = sp_finalizable s
                          + ledger_get (sp_frozen s) cycle ->
      spec_finalize cycle s s'.

(* =========================================================================
   §2.6  Slashing (relational)
   ========================================================================= *)

(** T5 Slash: L decreases by [penalty]; S unchanged; each F_t[k] reduced
    proportionally by the same fraction p/L (§2.6 Adaptive Slashing Context). *)
Inductive spec_slash (penalty : Z) (s s' : spec_state) : Prop :=
  | SpecSlash :
      0 <= penalty ->
      penalty <= sp_staking s ->
      sp_staking     s' = sp_staking     s - penalty ->
      sp_supply      s' = sp_supply      s ->
      sp_frozen      s' = slash_frozen (sp_frozen s) (sp_staking s) penalty ->
      sp_finalizable s' = sp_finalizable s ->
      spec_slash penalty s s'.

(* =========================================================================
   FA2.1  Transfer (relational)
   ========================================================================= *)

(** FA2.1 Transfer: per-user token balances shift; (L,S,F,E) are unchanged. *)
Inductive spec_fa2_transfer (s s' : spec_state) : Prop :=
  | SpecFA2Transfer :
      sp_staking     s' = sp_staking     s ->
      sp_supply      s' = sp_supply      s ->
      sp_frozen      s' = sp_frozen      s ->
      sp_finalizable s' = sp_finalizable s ->
      spec_fa2_transfer s s'.

(* =========================================================================
   §2.7  Invariant lemmas (direct projections from inductive constructors)
   ========================================================================= *)

Lemma spec_deposit_supply_grows delta s s' :
    spec_deposit delta s s' ->
    sp_supply s' = sp_supply s + mint_tokens (sp_staking s) (sp_supply s) delta.
Proof. intros [_ _ HS _ _]. exact HS. Qed.

Lemma spec_deposit_staking_grows delta s s' :
    spec_deposit delta s s' ->
    sp_staking s' = sp_staking s + delta.
Proof. intros [_ HL _ _ _]. exact HL. Qed.

Lemma spec_reward_supply_unchanged reward s s' :
    spec_reward reward s s' ->
    sp_supply s' = sp_supply s.
Proof. intros [_ _ HS _ _]. exact HS. Qed.

Lemma spec_reward_staking_grows reward s s' :
    spec_reward reward s s' ->
    sp_staking s' = sp_staking s + reward.
Proof. intros [_ HL _ _ _]. exact HL. Qed.

Lemma spec_redeem_supply_shrinks u cycle s s' :
    spec_redeem u cycle s s' ->
    sp_supply s' = sp_supply s - u.
Proof. intros [_ _ _ _ HS _ _]. exact HS. Qed.

Lemma spec_redeem_staking_shrinks u cycle s s' :
    spec_redeem u cycle s s' ->
    sp_staking s' = sp_staking s - token_to_tez (sp_staking s) (sp_supply s) u.
Proof. intros [_ _ v HL _ _ _]. exact HL. Qed.

Lemma spec_slash_supply_unchanged penalty s s' :
    spec_slash penalty s s' ->
    sp_supply s' = sp_supply s.
Proof. intros [_ _ _ HS _ _]. exact HS. Qed.

Lemma spec_slash_staking_shrinks penalty s s' :
    spec_slash penalty s s' ->
    sp_staking s' = sp_staking s - penalty.
Proof. intros [_ _ HL _ _ _]. exact HL. Qed.

Lemma spec_finalize_supply_unchanged cycle s s' :
    spec_finalize cycle s s' ->
    sp_supply s' = sp_supply s.
Proof. intros [_ HS _ _]. exact HS. Qed.

Lemma spec_finalize_staking_unchanged cycle s s' :
    spec_finalize cycle s s' ->
    sp_staking s' = sp_staking s.
Proof. intros [HL _ _ _]. exact HL. Qed.

Lemma spec_fa2_transfer_supply_unchanged s s' :
    spec_fa2_transfer s s' ->
    sp_supply s' = sp_supply s /\ sp_staking s' = sp_staking s.
Proof. intros [HL HS _ _]. split; assumption. Qed.

(** I2: Supply conservation — supply changes only via deposit (+) and redeem (−). *)
Lemma spec_deposit_supply_conservation delta s s' :
    spec_deposit delta s s' ->
    0 <= delta ->
    0 <= mint_tokens (sp_staking s) (sp_supply s) delta ->
    sp_supply s' >= sp_supply s.
Proof.
  intros [_ _ HS _ _] _ Hmt.
  rewrite HS. lia.
Qed.

(** I3: Bounded rate error under deposit (§2.7, Option A):
    0 ≤ (L + Δ) * S - L * (S + u) < L
    where u = mint_tokens L S Δ.
    (Equivalently: 0 ≤ (Δ * S) mod L < L.) *)
Lemma deposit_rate_error_bound delta s :
    0 <= delta ->
    0 < sp_staking s ->
    0 < sp_supply s ->
    let L := sp_staking s in
    let S := sp_supply s in
    let u := mint_tokens L S delta in
    0 <= (sp_staking s + delta) * sp_supply s
         - sp_staking s * (sp_supply s + u) < sp_staking s.
Proof.
  intros Hdelta HL HS. cbv zeta. unfold mint_tokens.
  (* With L > 0 and S > 0, the boot branch is never taken. *)
  destruct ((sp_staking s =? 0) || (sp_supply s =? 0)) eqn:Hboot.
  - apply Bool.orb_true_iff in Hboot. destruct Hboot as [HL0 | HS0].
    + apply Z.eqb_eq in HL0. lia.
    + apply Z.eqb_eq in HS0. lia.
  - apply Bool.orb_false_iff in Hboot. destruct Hboot as [HL0 HS0].
    set (q := delta * sp_supply s / sp_staking s).
    assert (Hdm : delta * sp_supply s = sp_staking s * q +
                  (delta * sp_supply s) mod sp_staking s)
      by (apply Z.div_mod; apply Z.eqb_neq in HL0; lia).
    assert (Hbd : 0 <= (delta * sp_supply s) mod sp_staking s < sp_staking s)
      by (apply Z.mod_pos_bound; apply Z.eqb_neq in HL0; lia).
    (* Reduce to linear arithmetic by isolating the polynomial identity *)
    assert (Hsimp : (sp_staking s + delta) * sp_supply s
                    - sp_staking s * (sp_supply s + q)
                    = delta * sp_supply s - sp_staking s * q)
      by ring.
    lia.
Qed.

(** When a staker holds the entire token supply [u = S], the tez value is
    exactly [L] — the floor division is exact.

    This formalises the last-redeemer special case: the implementation
    transfers [total_amount_of_tez] directly rather than computing
    [clst_tokens_to_tez]; our model computes
    [token_to_tez L S S = S*L/S = L] and agrees exactly. *)
Lemma last_redeemer_exact (L S : Z) :
    0 < S ->
    token_to_tez L S S = L.
Proof.
  intros HS.
  unfold token_to_tez.
  assert (HS0 : (S =? 0) = false) by (apply Z.eqb_neq; lia).
  rewrite HS0. rewrite Z.mul_comm. apply Z.div_mul. lia.
Qed.

Lemma spec_deposit_wf delta s s' :
    spec_wf s ->
    spec_deposit delta s s' ->
    spec_wf s'.
Proof.
  intros [HLnn [HSnn [HEnn HFnn]]] [Hd HL' HS' HF' HE'].
  unfold spec_wf. refine (conj _ (conj _ (conj _ _))).
  - rewrite HL'. lia.
  - rewrite HS'.
    assert (Hmt : 0 <= mint_tokens (sp_staking s) (sp_supply s) delta).
    { unfold mint_tokens.
      destruct ((sp_staking s =? 0) || (sp_supply s =? 0)) eqn:Hboot.
      - lia.
      - apply Bool.orb_false_iff in Hboot. destruct Hboot as [HL0 _].
        apply Z.div_pos.
        + apply Z.mul_nonneg_nonneg; lia.
        + apply Z.eqb_neq in HL0; lia. }
    lia.
  - rewrite HE'. exact HEnn.
  - rewrite HF'. exact HFnn.
Qed.

Lemma spec_reward_wf reward s s' :
    spec_wf s ->
    spec_reward reward s s' ->
    spec_wf s'.
Proof.
  intros [HLnn [HSnn [HEnn HFnn]]] [Hr HL' HS' HF' HE'].
  unfold spec_wf. refine (conj _ (conj _ (conj _ _))).
  - rewrite HL'. lia.
  - rewrite HS'. exact HSnn.
  - rewrite HE'. exact HEnn.
  - rewrite HF'. exact HFnn.
Qed.

Lemma spec_redeem_wf u cycle s s' :
    spec_wf s ->
    spec_redeem u cycle s s' ->
    spec_wf s'.
Proof.
  intros [HLnn [HSnn [HEnn HFnn]]] [Hu Hule v HL' HS' HF' HE'].
  assert (Hv : v = token_to_tez (sp_staking s) (sp_supply s) u) by reflexivity.
  assert (Hvnn : 0 <= v).
  { rewrite Hv. unfold token_to_tez.
    destruct (sp_supply s =? 0) eqn:HS0.
    - lia.
    - apply Z.div_pos.
      + apply Z.mul_nonneg_nonneg; lia.
      + apply Z.eqb_neq in HS0. lia. }
  assert (HvleL : v <= sp_staking s).
  { rewrite Hv. unfold token_to_tez.
    destruct (sp_supply s =? 0) eqn:HS0.
    - apply Z.eqb_eq in HS0. lia.
    - apply Z.div_le_upper_bound.
      + apply Z.eqb_neq in HS0. lia.
      + apply Z.mul_le_mono_nonneg_r; lia. }
  assert (Hfcycle : 0 <= ledger_get (sp_frozen s) cycle)
    by (apply ledger_get_nonneg; exact HFnn).
  unfold spec_wf. refine (conj _ (conj _ (conj _ _))).
  - rewrite HL'. lia.
  - rewrite HS'. lia.
  - rewrite HE'. exact HEnn.
  - rewrite HF'. apply nonneg_ledger_set. exact HFnn. lia.
Qed.

Lemma spec_finalize_wf cycle s s' :
    spec_wf s ->
    spec_finalize cycle s s' ->
    spec_wf s'.
Proof.
  intros [HLnn [HSnn [HEnn HFnn]]] [HL' HS' HF' HE'].
  assert (Hfrz : 0 <= ledger_get (sp_frozen s) cycle)
    by (apply ledger_get_nonneg; exact HFnn).
  unfold spec_wf. refine (conj _ (conj _ (conj _ _))).
  - rewrite HL'. exact HLnn.
  - rewrite HS'. exact HSnn.
  - rewrite HE'. lia.
  - rewrite HF'. apply nonneg_ledger_set. exact HFnn. lia.
Qed.

Lemma spec_slash_wf penalty s s' :
    spec_wf s ->
    spec_slash penalty s s' ->
    spec_wf s'.
Proof.
  intros [HLnn [HSnn [HEnn HFnn]]] [Hpnn Hple HL' HS' HF' HE'].
  unfold spec_wf. refine (conj _ (conj _ (conj _ _))).
  - rewrite HL'. lia.
  - rewrite HS'. exact HSnn.
  - rewrite HE'. exact HEnn.
  - rewrite HF'. unfold slash_frozen.
    intros k v Hin. apply in_map_iff in Hin.
    destruct Hin as [[c w] [Heq Hinc]]. simpl in Heq.
    injection Heq as _ <-.
    unfold slash_bucket.
    destruct (sp_staking s =? 0) eqn:HL0.
    + exact (HFnn c w Hinc).
    + apply Z.div_pos.
      * apply Z.mul_nonneg_nonneg.
        { exact (HFnn c w Hinc). }
        { apply Z.eqb_neq in HL0. lia. }
      * apply Z.eqb_neq in HL0. lia.
Qed.
