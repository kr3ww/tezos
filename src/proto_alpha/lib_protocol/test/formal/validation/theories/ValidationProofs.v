(** ValidationProofs — Soundness: co-valid operations can always be applied.

    Main theorem:
      [co_valid ops → safe_to_apply ops]

    Proof outline:
    1. Four [validate_all_X_ok] lemmas: if [validate_all cs ops] succeeds then
       the X-keys in [ops] are pairwise distinct (NoDup) AND disjoint from
       [cs.(X_seen)] — one lemma per pass (consensus, voting, anonymous, manager).
    2. [apply_all_nodups_ok]: if all four NoDup+disjoint conditions hold then
       [apply_all st ops] succeeds.
    3. [soundness]: combine (1) and (2) starting from empty states.
    4. [soundness_prefix]: any prefix of a co-valid list is safe to apply.
*)

From ValidationSpec Require Import ValidationTypes.
From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.


(* =========================================================================
   Step 1a — consensus invariant
   ========================================================================= *)

Lemma validate_all_consensus_ok : forall ops cs cs',
    validate_all cs ops = inr cs' ->
    NoDup (extract_consensus ops) /\
    (forall k, In k (extract_consensus ops) -> ~ In k cs.(consensus_seen)).
Proof.
  induction ops as [| op rest IH].
  - intros cs cs' H. injection H as H. subst.
    split; [constructor | intros k Hk; inversion Hk].
  - intros cs cs' H.
    destruct op as [key | key | key | src |].
    (* OpConsensus key — own pass *)
    + destruct (validate_op cs (OpConsensus key)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpConsensus key :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpConsensus key :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_consensus_ok cs key cs1 Hop) as [Hni [Hc1 _]].
        destruct (IH cs1 cs' H) as [Hnd Hfr].
        simpl.
        assert (Hnk : ~ In key (extract_consensus rest)).
        { intro Hk. apply (Hfr key Hk). rewrite Hc1. left. reflexivity. }
        split.
        -- constructor; [exact Hnk | exact Hnd].
        -- intros k Hk. simpl in Hk. destruct Hk as [Heq | Hk'].
           ++ subst. exact Hni.
           ++ intro Hcs. apply (Hfr k Hk'). rewrite Hc1. right. exact Hcs.
    (* OpVoting key — consensus_seen unchanged *)
    + destruct (validate_op cs (OpVoting key)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpVoting key :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpVoting key :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_voting_ok cs key cs1 Hop) as [_ [Hc1 _]].
        destruct (IH cs1 cs' H) as [Hnd Hfr].
        simpl. split.
        -- exact Hnd.
        -- intros k Hk. intro Hcs. apply (Hfr k Hk). rewrite Hc1. exact Hcs.
    (* OpAnonymous key — consensus_seen unchanged *)
    + destruct (validate_op cs (OpAnonymous key)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpAnonymous key :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpAnonymous key :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_anonymous_ok cs key cs1 Hop) as [_ [Hc1 _]].
        destruct (IH cs1 cs' H) as [Hnd Hfr].
        simpl. split.
        -- exact Hnd.
        -- intros k Hk. intro Hcs. apply (Hfr k Hk). rewrite Hc1. exact Hcs.
    (* OpManager src — consensus_seen unchanged *)
    + destruct (validate_op cs (OpManager src)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpManager src :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpManager src :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_manager_ok cs src cs1 Hop) as [_ [Hc1 _]].
        destruct (IH cs1 cs' H) as [Hnd Hfr].
        simpl. split.
        -- exact Hnd.
        -- intros k Hk. intro Hcs. apply (Hfr k Hk). rewrite Hc1. exact Hcs.
    (* OpNoop — identity *)
    + assert (Hnxt : validate_all cs (OpNoop :: rest) = validate_all cs rest)
        by (cbn [validate_all validate_op]; reflexivity).
      rewrite Hnxt in H.
      simpl. exact (IH cs cs' H).
Qed.

(* =========================================================================
   Step 1b — voting invariant
   ========================================================================= *)

Lemma validate_all_voting_ok : forall ops cs cs',
    validate_all cs ops = inr cs' ->
    NoDup (extract_voting ops) /\
    (forall k, In k (extract_voting ops) -> ~ In k cs.(voting_seen)).
Proof.
  induction ops as [| op rest IH].
  - intros cs cs' H. injection H as H. subst.
    split; [constructor | intros k Hk; inversion Hk].
  - intros cs cs' H.
    destruct op as [key | key | key | src |].
    (* OpConsensus key — voting_seen unchanged *)
    + destruct (validate_op cs (OpConsensus key)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpConsensus key :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpConsensus key :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_consensus_ok cs key cs1 Hop) as [_ [_ [Hv1 _]]].
        destruct (IH cs1 cs' H) as [Hnd Hfr].
        simpl. split.
        -- exact Hnd.
        -- intros k Hk. intro Hvs. apply (Hfr k Hk). rewrite Hv1. exact Hvs.
    (* OpVoting key — own pass *)
    + destruct (validate_op cs (OpVoting key)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpVoting key :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpVoting key :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_voting_ok cs key cs1 Hop) as [Hni [_ [Hv1 _]]].
        destruct (IH cs1 cs' H) as [Hnd Hfr].
        simpl.
        assert (Hnk : ~ In key (extract_voting rest)).
        { intro Hk. apply (Hfr key Hk). rewrite Hv1. left. reflexivity. }
        split.
        -- constructor; [exact Hnk | exact Hnd].
        -- intros k Hk. simpl in Hk. destruct Hk as [Heq | Hk'].
           ++ subst. exact Hni.
           ++ intro Hvs. apply (Hfr k Hk'). rewrite Hv1. right. exact Hvs.
    (* OpAnonymous key — voting_seen unchanged *)
    + destruct (validate_op cs (OpAnonymous key)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpAnonymous key :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpAnonymous key :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_anonymous_ok cs key cs1 Hop) as [_ [_ [Hv1 _]]].
        destruct (IH cs1 cs' H) as [Hnd Hfr].
        simpl. split.
        -- exact Hnd.
        -- intros k Hk. intro Hvs. apply (Hfr k Hk). rewrite Hv1. exact Hvs.
    (* OpManager src — voting_seen unchanged *)
    + destruct (validate_op cs (OpManager src)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpManager src :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpManager src :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_manager_ok cs src cs1 Hop) as [_ [_ [Hv1 _]]].
        destruct (IH cs1 cs' H) as [Hnd Hfr].
        simpl. split.
        -- exact Hnd.
        -- intros k Hk. intro Hvs. apply (Hfr k Hk). rewrite Hv1. exact Hvs.
    (* OpNoop — identity *)
    + assert (Hnxt : validate_all cs (OpNoop :: rest) = validate_all cs rest)
        by (cbn [validate_all validate_op]; reflexivity).
      rewrite Hnxt in H.
      simpl. exact (IH cs cs' H).
Qed.

(* =========================================================================
   Step 1c — anonymous invariant
   ========================================================================= *)

Lemma validate_all_anonymous_ok : forall ops cs cs',
    validate_all cs ops = inr cs' ->
    NoDup (extract_anonymous ops) /\
    (forall k, In k (extract_anonymous ops) -> ~ In k cs.(anonymous_seen)).
Proof.
  induction ops as [| op rest IH].
  - intros cs cs' H. injection H as H. subst.
    split; [constructor | intros k Hk; inversion Hk].
  - intros cs cs' H.
    destruct op as [key | key | key | src |].
    (* OpConsensus key — anonymous_seen unchanged *)
    + destruct (validate_op cs (OpConsensus key)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpConsensus key :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpConsensus key :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_consensus_ok cs key cs1 Hop) as [_ [_ [_ [Ha1 _]]]].
        destruct (IH cs1 cs' H) as [Hnd Hfr].
        simpl. split.
        -- exact Hnd.
        -- intros k Hk. intro Has. apply (Hfr k Hk). rewrite Ha1. exact Has.
    (* OpVoting key — anonymous_seen unchanged *)
    + destruct (validate_op cs (OpVoting key)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpVoting key :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpVoting key :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_voting_ok cs key cs1 Hop) as [_ [_ [_ [Ha1 _]]]].
        destruct (IH cs1 cs' H) as [Hnd Hfr].
        simpl. split.
        -- exact Hnd.
        -- intros k Hk. intro Has. apply (Hfr k Hk). rewrite Ha1. exact Has.
    (* OpAnonymous key — own pass *)
    + destruct (validate_op cs (OpAnonymous key)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpAnonymous key :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpAnonymous key :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_anonymous_ok cs key cs1 Hop) as [Hni [_ [_ [Ha1 _]]]].
        destruct (IH cs1 cs' H) as [Hnd Hfr].
        simpl.
        assert (Hnk : ~ In key (extract_anonymous rest)).
        { intro Hk. apply (Hfr key Hk). rewrite Ha1. left. reflexivity. }
        split.
        -- constructor; [exact Hnk | exact Hnd].
        -- intros k Hk. simpl in Hk. destruct Hk as [Heq | Hk'].
           ++ subst. exact Hni.
           ++ intro Has. apply (Hfr k Hk'). rewrite Ha1. right. exact Has.
    (* OpManager src — anonymous_seen unchanged *)
    + destruct (validate_op cs (OpManager src)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpManager src :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpManager src :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_manager_ok cs src cs1 Hop) as [_ [_ [_ [Ha1 _]]]].
        destruct (IH cs1 cs' H) as [Hnd Hfr].
        simpl. split.
        -- exact Hnd.
        -- intros k Hk. intro Has. apply (Hfr k Hk). rewrite Ha1. exact Has.
    (* OpNoop — identity *)
    + assert (Hnxt : validate_all cs (OpNoop :: rest) = validate_all cs rest)
        by (cbn [validate_all validate_op]; reflexivity).
      rewrite Hnxt in H.
      simpl. exact (IH cs cs' H).
Qed.

(* =========================================================================
   Step 1d — manager invariant
   ========================================================================= *)

Lemma validate_all_managers_ok : forall ops cs cs',
    validate_all cs ops = inr cs' ->
    NoDup (extract_managers ops) /\
    (forall src, In src (extract_managers ops) -> ~ In src cs.(manager_seen)).
Proof.
  induction ops as [| op rest IH].
  - intros cs cs' H. injection H as H. subst.
    split; [constructor | intros src Hin; inversion Hin].
  - intros cs cs' H.
    destruct op as [key | key | key | src |].
    (* OpConsensus key — manager_seen unchanged *)
    + destruct (validate_op cs (OpConsensus key)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpConsensus key :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpConsensus key :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_consensus_ok cs key cs1 Hop) as [_ [_ [_ [_ Hm1]]]].
        destruct (IH cs1 cs' H) as [Hnd Hfr].
        simpl. split.
        -- exact Hnd.
        -- intros s Hs. intro Hms. apply (Hfr s Hs). rewrite Hm1. exact Hms.
    (* OpVoting key — manager_seen unchanged *)
    + destruct (validate_op cs (OpVoting key)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpVoting key :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpVoting key :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_voting_ok cs key cs1 Hop) as [_ [_ [_ [_ Hm1]]]].
        destruct (IH cs1 cs' H) as [Hnd Hfr].
        simpl. split.
        -- exact Hnd.
        -- intros s Hs. intro Hms. apply (Hfr s Hs). rewrite Hm1. exact Hms.
    (* OpAnonymous key — manager_seen unchanged *)
    + destruct (validate_op cs (OpAnonymous key)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpAnonymous key :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpAnonymous key :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_anonymous_ok cs key cs1 Hop) as [_ [_ [_ [_ Hm1]]]].
        destruct (IH cs1 cs' H) as [Hnd Hfr].
        simpl. split.
        -- exact Hnd.
        -- intros s Hs. intro Hms. apply (Hfr s Hs). rewrite Hm1. exact Hms.
    (* OpManager src — own pass *)
    + destruct (validate_op cs (OpManager src)) as [e | cs1] eqn:Hop.
      * exfalso.
        assert (Hc : validate_all cs (OpManager src :: rest) = inl e)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hc in H. discriminate.
      * assert (Hnxt : validate_all cs (OpManager src :: rest) = validate_all cs1 rest)
          by (cbn [validate_all]; rewrite Hop; reflexivity).
        rewrite Hnxt in H.
        destruct (validate_op_manager_ok cs src cs1 Hop) as [Hni [_ [_ [_ Hm1]]]].
        destruct (IH cs1 cs' H) as [Hnd_rest Hfr_rest].
        simpl. split.
        -- constructor.
           ++ intro Hin_rest.
              apply (Hfr_rest src Hin_rest). rewrite Hm1. left. reflexivity.
           ++ exact Hnd_rest.
        -- intros src' Hin'.
           simpl in Hin'. destruct Hin' as [Heq | Hin_rest].
           ++ subst. exact Hni.
           ++ intro Hin_cs.
              apply (Hfr_rest src' Hin_rest). rewrite Hm1. right. exact Hin_cs.
    (* OpNoop — identity *)
    + assert (Hnxt : validate_all cs (OpNoop :: rest) = validate_all cs rest)
        by (cbn [validate_all validate_op]; reflexivity).
      rewrite Hnxt in H.
      simpl. exact (IH cs cs' H).
Qed.

(* =========================================================================
   Step 2 — apply_all succeeds when all four passes have NoDup keys
   ========================================================================= *)

(** If for each pass X the X-keys in [ops] are pairwise distinct and disjoint
    from [st.(applied_X)], then [apply_all st ops] succeeds. *)
Lemma apply_all_nodups_ok : forall ops st,
    NoDup (extract_consensus ops) ->
    (forall k, In k (extract_consensus ops) -> ~ In k st.(applied_consensus)) ->
    NoDup (extract_voting ops) ->
    (forall k, In k (extract_voting ops) -> ~ In k st.(applied_voting)) ->
    NoDup (extract_anonymous ops) ->
    (forall k, In k (extract_anonymous ops) -> ~ In k st.(applied_anonymous)) ->
    NoDup (extract_managers ops) ->
    (forall k, In k (extract_managers ops) -> ~ In k st.(applied_managers)) ->
    exists st', apply_all st ops = Some st'.
Proof.
  induction ops as [| op rest IH].
  - intros st _ _ _ _ _ _ _ _. exists st. reflexivity.
  - intros st HndC HfrC HndV HfrV HndA HfrA HndM HfrM.
    destruct op as [key | key | key | src |].
    (* OpConsensus key *)
    + simpl in HndC, HfrC.
      inversion HndC as [| ? ? HnkC HndC']. subst.
      assert (HnotC : ~ In key st.(applied_consensus))
        by exact (HfrC key (or_introl eq_refl)).
      apply existsb_zeqb_false in HnotC.
      assert (Haop : apply_op st (OpConsensus key) =
                     Some {| applied_consensus := key :: st.(applied_consensus);
                              applied_voting    := st.(applied_voting);
                              applied_anonymous := st.(applied_anonymous);
                              applied_managers  := st.(applied_managers) |}).
      { cbn [apply_op]. rewrite HnotC. reflexivity. }
      cbn [apply_all]. rewrite Haop.
      apply IH.
      * exact HndC'.
      * intros k Hk Hin. simpl in Hin. destruct Hin as [Heq | Hin'].
        -- subst. exact (HnkC Hk).
        -- exact (HfrC k (or_intror Hk) Hin').
      * exact HndV.
      * exact HfrV.
      * exact HndA.
      * exact HfrA.
      * exact HndM.
      * exact HfrM.
    (* OpVoting key *)
    + simpl in HndV, HfrV.
      inversion HndV as [| ? ? HnkV HndV']. subst.
      assert (HnotV : ~ In key st.(applied_voting))
        by exact (HfrV key (or_introl eq_refl)).
      apply existsb_zeqb_false in HnotV.
      assert (Haop : apply_op st (OpVoting key) =
                     Some {| applied_consensus := st.(applied_consensus);
                              applied_voting    := key :: st.(applied_voting);
                              applied_anonymous := st.(applied_anonymous);
                              applied_managers  := st.(applied_managers) |}).
      { cbn [apply_op]. rewrite HnotV. reflexivity. }
      cbn [apply_all]. rewrite Haop.
      apply IH.
      * exact HndC.
      * exact HfrC.
      * exact HndV'.
      * intros k Hk Hin. simpl in Hin. destruct Hin as [Heq | Hin'].
        -- subst. exact (HnkV Hk).
        -- exact (HfrV k (or_intror Hk) Hin').
      * exact HndA.
      * exact HfrA.
      * exact HndM.
      * exact HfrM.
    (* OpAnonymous key *)
    + simpl in HndA, HfrA.
      inversion HndA as [| ? ? HnkA HndA']. subst.
      assert (HnotA : ~ In key st.(applied_anonymous))
        by exact (HfrA key (or_introl eq_refl)).
      apply existsb_zeqb_false in HnotA.
      assert (Haop : apply_op st (OpAnonymous key) =
                     Some {| applied_consensus := st.(applied_consensus);
                              applied_voting    := st.(applied_voting);
                              applied_anonymous := key :: st.(applied_anonymous);
                              applied_managers  := st.(applied_managers) |}).
      { cbn [apply_op]. rewrite HnotA. reflexivity. }
      cbn [apply_all]. rewrite Haop.
      apply IH.
      * exact HndC.
      * exact HfrC.
      * exact HndV.
      * exact HfrV.
      * exact HndA'.
      * intros k Hk Hin. simpl in Hin. destruct Hin as [Heq | Hin'].
        -- subst. exact (HnkA Hk).
        -- exact (HfrA k (or_intror Hk) Hin').
      * exact HndM.
      * exact HfrM.
    (* OpManager src *)
    + simpl in HndM, HfrM.
      inversion HndM as [| ? ? HnkM HndM']. subst.
      assert (HnotM : ~ In src st.(applied_managers))
        by exact (HfrM src (or_introl eq_refl)).
      apply existsb_zeqb_false in HnotM.
      assert (Haop : apply_op st (OpManager src) =
                     Some {| applied_consensus := st.(applied_consensus);
                              applied_voting    := st.(applied_voting);
                              applied_anonymous := st.(applied_anonymous);
                              applied_managers  := src :: st.(applied_managers) |}).
      { cbn [apply_op]. rewrite HnotM. reflexivity. }
      cbn [apply_all]. rewrite Haop.
      apply IH.
      * exact HndC.
      * exact HfrC.
      * exact HndV.
      * exact HfrV.
      * exact HndA.
      * exact HfrA.
      * exact HndM'.
      * intros k Hk Hin. simpl in Hin. destruct Hin as [Heq | Hin'].
        -- subst. exact (HnkM Hk).
        -- exact (HfrM k (or_intror Hk) Hin').
    (* OpNoop *)
    + cbn [apply_all apply_op]. apply IH; assumption.
Qed.

(* =========================================================================
   Step 3 — main soundness theorem
   ========================================================================= *)

(** Any co-valid operation list can be fully applied without failure. *)
Theorem soundness : forall ops,
    co_valid ops -> safe_to_apply ops.
Proof.
  intros ops [cs Hv].
  destruct (validate_all_consensus_ok ops empty_cs cs Hv) as [HndC HfrC].
  destruct (validate_all_voting_ok   ops empty_cs cs Hv) as [HndV HfrV].
  destruct (validate_all_anonymous_ok ops empty_cs cs Hv) as [HndA HfrA].
  destruct (validate_all_managers_ok  ops empty_cs cs Hv) as [HndM HfrM].
  unfold safe_to_apply.
  apply (apply_all_nodups_ok ops empty_as).
  - exact HndC.
  - intros k Hk. simpl. exact (HfrC k Hk).
  - exact HndV.
  - intros k Hk. simpl. exact (HfrV k Hk).
  - exact HndA.
  - intros k Hk. simpl. exact (HfrA k Hk).
  - exact HndM.
  - intros k Hk. simpl. exact (HfrM k Hk).
Qed.

(* =========================================================================
   Supporting lemma — validate_all succeeds on any prefix
   ========================================================================= *)

Lemma validate_all_prefix_ok : forall ops1 ops2 cs,
    (exists cs', validate_all cs (ops1 ++ ops2) = inr cs') ->
    (exists cs1, validate_all cs ops1 = inr cs1).
Proof.
  induction ops1 as [| op rest IH].
  - intros ops2 cs _. exists cs. reflexivity.
  - intros ops2 cs [cs' Hv].
    simpl in Hv |- *.
    destruct (validate_op cs op) as [e | cs1] eqn:Hop; [discriminate|].
    exact (IH ops2 cs1 (ex_intro _ cs' Hv)).
Qed.

(* =========================================================================
   Step 4 — any prefix of a co-valid list is safe to apply
   ========================================================================= *)

Theorem soundness_prefix : forall ops1 ops2,
    co_valid (ops1 ++ ops2) -> safe_to_apply ops1.
Proof.
  intros ops1 ops2 Hcov.
  apply soundness.
  exact (validate_all_prefix_ok ops1 ops2 empty_cs Hcov).
Qed.
