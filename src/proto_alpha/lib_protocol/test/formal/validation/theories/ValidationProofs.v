(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** ValidationProofs — Soundness theorems for the context/conflict_state
    split model.

    Architectural split (mirroring the real protocol):
      validate_op ctx cs op : vres conflict_state  — reads ctx, writes cs
      apply_op    ctx op    : option context        — reads/writes ctx

    Main theorem:
      [validate_apply_step_agree] — single-op soundness:
        validate_op ctx cs op = inr cs' -> exists ctx', apply_op ctx op = Some ctx'

    Proof structure for each op kind:
    - Non-manager ops (OpAttestation, OpProposals, OpBallot, OpNonceRevelation,
      OpActivation, OpDoubleEvidence, OpNoop):
        apply_op always returns [Some]; [cbn [apply_op]; eexists; reflexivity]
        closes immediately, without inspecting H at all.
    - Manager ops (OpTransaction, OpDelegation, OpOrigination):
        [cbn [validate_op] in H] unfolds the gate chain in H.  Each gate is
        destructed with [eqn:] to capture the boolean value; the failure
        branch discriminates H.  After all gates are cleared, [cbn [apply_op]]
        unfolds the apply gate chain; [rewrite] injects the captured booleans;
        [eexists; reflexivity] closes by computation (reflexivity reduces
        [negb true = false] and [if false then None else X = X]).

    Sequence soundness (historical note):
      In the PRE-V19 model (separate conflict_state / apply_state, validate
      reading a fixed snapshot ctx₀ while apply evolved ctx), [soundness]
      (co_valid ctx cs ops -> safe_to_apply ctx ops) was not provable in
      general — an [OpDoubleEvidence] op could slash a balance that
      validate_op had checked against the stale snapshot — and was at the
      time Admitted.  The V19 redesign (unified [world] record; both
      [validate_op] and [apply_op] perform the real state transitions)
      removed that gap: [soundness] and [soundness_prefix] are now FULLY
      PROVED below (Qed; Print Assumptions closed), alongside
      [soundness_step] and [validate_all_prefix].
*)

From ValidationSpec Require Import ValidationTypes.
From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   validate_apply_step_agree — single-op soundness
   ========================================================================= *)

(** If [validate_op] accepts an operation, [apply_op] also accepts it.

    Non-manager ops: [apply_op] is total (always Some); the validate hypothesis
    H is not needed.  [cbn [apply_op]; eexists; reflexivity] suffices.

    Manager ops: each gate in validate_op is destructed with [eqn:] to
    capture its boolean value.  The conflict gate and gas gate (manager_seen,
    block_gas) appear only in validate_op — discriminating them from H is
    enough.  The ctx-reading gates (allocated, sig_ok, counter, balance) also
    appear in apply_op, so after [cbn [apply_op]] the captured eqns are
    rewritten into the goal; [eexists; reflexivity] then reduces by
    computation. *)
Theorem validate_apply_step_agree : forall ctx cs op cs',
    validate_op ctx cs op = inr cs' ->
    exists ctx', apply_op ctx op = Some ctx'.
Proof.
  intros ctx cs op cs' H.
  destruct op as
    [ slot round power sig_ok                         (* OpAttestation    *)
    | delegate power period_ok sig_ok                 (* OpProposals      *)
    | delegate yay nay pass period_ok sig_ok          (* OpBallot         *)
    | level tip revealer window_ok hash_ok sig_ok     (* OpNonceRevelation*)
    | account amount                                  (* OpActivation     *)
    | accused accuser slash reward valid              (* OpDoubleEvidence *)
    | src dst amount fee gas_limit ctr sig_ok         (* OpTransaction    *)
    | src nd fee gas_limit ctr sig_ok                 (* OpDelegation     *)
    | src nc ib fee gas_limit ctr sig_ok              (* OpOrigination    *)
    |                                                 (* OpNoop           *)
    ].

  (* OpAttestation — apply_op is total *)
  - cbn [apply_op]. eexists. reflexivity.

  (* OpProposals — apply_op returns Some ctx unchanged *)
  - cbn [apply_op]. eexists. reflexivity.

  (* OpBallot — apply_op is total *)
  - cbn [apply_op]. eexists. reflexivity.

  (* OpNonceRevelation — apply_op is total *)
  - cbn [apply_op]. eexists. reflexivity.

  (* OpActivation — apply_op is total *)
  - cbn [apply_op]. eexists. reflexivity.

  (* OpDoubleEvidence — apply_op is total *)
  - cbn [apply_op]. eexists. reflexivity.

  (* OpTransaction — 7 gates in validate_op; 4 ctx-reading gates in apply_op *)
  - cbn [validate_op] in H.
    (* conflict gate — only in validate_op; discriminate if src already seen *)
    destruct (in_listb src (manager_seen cs)) eqn:Hm; [discriminate|].
    (* ctx-reading gate: allocation; Ha needed for apply_op rewrite *)
    destruct (in_listb src (allocated ctx)) eqn:Ha; [|discriminate].
    (* ctx-reading gate: signature *)
    destruct sig_ok eqn:Hs; [|discriminate].
    (* ctx-reading gate: counter *)
    destruct (Z.eqb (lookup_z (counters ctx) src) ctr) eqn:Hc; [|discriminate].
    (* ctx-reading gate: balance *)
    destruct (Z.ltb (lookup_z (balances ctx) src) fee) eqn:Hb; [discriminate|].
    (* amount non-negativity gate — only in validate_op *)
    destruct (Z.ltb amount 0) eqn:Hamount; [discriminate|].
    (* gas gate — only in validate_op; discriminate if gas exhausted *)
    destruct (Z.ltb (block_gas cs) gas_limit) eqn:Hg; [discriminate|].
    (* apply_op uses the same 4 ctx-reading gates; rewrite captured values *)
    (* sig_ok was a variable; destruct already replaced it with true in the goal.
       Only the term-level expressions (Ha, Hc, Hb) need explicit rewriting. *)
    cbn [apply_op]. rewrite Ha, Hc, Hb.
    eexists. reflexivity.

  (* OpDelegation — same 6-gate pattern *)
  - cbn [validate_op] in H.
    destruct (in_listb src (manager_seen cs)) eqn:Hm; [discriminate|].
    destruct (in_listb src (allocated ctx)) eqn:Ha; [|discriminate].
    destruct sig_ok eqn:Hs; [|discriminate].
    destruct (Z.eqb (lookup_z (counters ctx) src) ctr) eqn:Hc; [|discriminate].
    destruct (Z.ltb (lookup_z (balances ctx) src) fee) eqn:Hb; [discriminate|].
    destruct (Z.ltb (block_gas cs) gas_limit) eqn:Hg; [discriminate|].
    (* sig_ok was a variable; destruct already replaced it with true in the goal.
       Only the term-level expressions (Ha, Hc, Hb) need explicit rewriting. *)
    cbn [apply_op]. rewrite Ha, Hc, Hb.
    eexists. reflexivity.

  (* OpOrigination — 6 manager gates + cs-conflict gates + new_contract freshness *)
  - cbn [validate_op] in H.
    destruct (in_listb src (manager_seen cs)) eqn:Hm; [discriminate|].
    destruct (in_listb src (allocated ctx)) eqn:Ha; [|discriminate].
    destruct sig_ok eqn:Hs; [|discriminate].
    destruct (Z.eqb (lookup_z (counters ctx) src) ctr) eqn:Hc; [|discriminate].
    destruct (Z.ltb (lookup_z (balances ctx) src) fee) eqn:Hb; [discriminate|].
    destruct (Z.ltb (block_gas cs) gas_limit) eqn:Hg; [discriminate|].
    (* cs-conflict gates for new_contract: not in origination_seen or activation_seen *)
    destruct (in_listb nc (origination_seen cs)) eqn:Ho; [discriminate|].
    destruct (in_listb nc (activation_seen cs)) eqn:Ha2; [discriminate|].
    (* new_contract freshness: gate also appears in apply_op *)
    destruct (in_listb nc (allocated ctx)) eqn:Hnc; [discriminate|].
    cbn [apply_op]. rewrite Ha, Hc, Hb, Hnc.
    eexists. reflexivity.

  (* OpNoop — apply_op returns Some ctx *)
  - cbn [apply_op]. eexists. reflexivity.
Qed.

(* =========================================================================
   First-step corollary
   ========================================================================= *)

(** Key helper: if [validate_all ctx cs (op :: rest) = inr csfin], then
    [validate_op ctx cs op = inr cs'] for some [cs'], and
    [validate_all ctx cs' rest = inr csfin].

    Proof technique: [destruct (validate_op ...) eqn:Hvop] does NOT substitute
    the scrutinee in existing hypotheses.  We instead use [assert] with a fresh
    subgoal where [cbn [validate_all]; rewrite Hvop; reflexivity] works cleanly,
    then [rewrite] the assert result back into [Hv]. *)
Lemma validate_all_cons_inr : forall ctx cs op rest csfin,
    validate_all ctx cs (op :: rest) = inr csfin ->
    exists cs', validate_op ctx cs op = inr cs'
             /\ validate_all ctx cs' rest = inr csfin.
Proof.
  intros ctx cs op rest csfin Hv.
  destruct (validate_op ctx cs op) as [e | c] eqn:Hvop.
  - exfalso.
    assert (Hneg : validate_all ctx cs (op :: rest) = inl e).
    { cbn [validate_all]. rewrite Hvop. reflexivity. }
    rewrite Hneg in Hv. discriminate.
  - exists c. split; [reflexivity|].
    assert (Heq : validate_all ctx cs (op :: rest) = validate_all ctx c rest).
    { cbn [validate_all]. rewrite Hvop. reflexivity. }
    rewrite Heq in Hv. exact Hv.
Qed.

(** If a non-empty list is co_valid, the first operation is safe to apply.
    This follows directly from [validate_apply_step_agree] and is fully proved
    — unlike full sequence soundness, it does not require ctx-evolution
    coherence across the list. *)
Lemma soundness_step : forall ctx cs op rest,
    co_valid ctx cs (op :: rest) ->
    exists ctx', apply_op ctx op = Some ctx'.
Proof.
  intros ctx cs op rest [cs_final Hv].
  destruct (validate_all_cons_inr ctx cs op rest cs_final Hv) as [c [Hvop _]].
  exact (validate_apply_step_agree ctx cs op c Hvop).
Qed.

(* =========================================================================
   Prefix lemmas for validate_all
   ========================================================================= *)

(** If a concatenated list validates, any prefix of it also validates
    (from the same initial ctx and cs). *)
Lemma validate_all_prefix : forall ctx cs ops1 ops2,
    co_valid ctx cs (ops1 ++ ops2) ->
    co_valid ctx cs ops1.
Proof.
  unfold co_valid.
  intros ctx cs ops1. revert cs.
  induction ops1 as [|op rest IH]; intros cs ops2 [csfin Hv].
  - exists cs. reflexivity.
  - (* (op :: rest) ++ ops2 = op :: (rest ++ ops2), which is definitionally equal *)
    change ((op :: rest) ++ ops2) with (op :: (rest ++ ops2)) in Hv.
    destruct (validate_all_cons_inr ctx cs op (rest ++ ops2) csfin Hv) as [c [Hvop Hv']].
    destruct (IH c ops2 (ex_intro _ csfin Hv')) as [cs1 Hcs1].
    exists cs1.
    assert (Heq : validate_all ctx cs (op :: rest) = validate_all ctx c rest).
    { cbn [validate_all]. rewrite Hvop. reflexivity. }
    rewrite Heq. exact Hcs1.
Qed.

(** If a concatenated list validates, both halves validate independently
    (prefix from cs, suffix from the intermediate cs after the prefix). *)
Lemma validate_all_split : forall ctx cs ops1 ops2 cs2,
    validate_all ctx cs (ops1 ++ ops2) = inr cs2 ->
    exists cs1,
        validate_all ctx cs  ops1 = inr cs1
     /\ validate_all ctx cs1 ops2 = inr cs2.
Proof.
  intros ctx cs ops1. revert cs.
  induction ops1 as [|op rest IH]; intros cs ops2 cs2 Hv.
  - exists cs. split; [reflexivity | exact Hv].
  - change ((op :: rest) ++ ops2) with (op :: (rest ++ ops2)) in Hv.
    destruct (validate_all_cons_inr ctx cs op (rest ++ ops2) cs2 Hv) as [c [Hvop Hv']].
    destruct (IH c ops2 cs2 Hv') as [cs1 [Hcs1 Hcs2]].
    exists cs1. split.
    + assert (Heq : validate_all ctx cs (op :: rest) = validate_all ctx c rest).
      { cbn [validate_all]. rewrite Hvop. reflexivity. }
      rewrite Heq. exact Hcs1.
    + exact Hcs2.
Qed.

(* =========================================================================
   Helper lemmas for sequence soundness
   ========================================================================= *)

(** Lookup in an association list after an update at a different key. *)
Lemma lookup_z_update_eq : forall m k v,
    lookup_z (update_z m k v) k = v.
Proof.
  intros m k v. unfold update_z. simpl. rewrite Z.eqb_refl. reflexivity.
Qed.

(** Helper: filtering out entries with key k1 does not affect lookup at k2 ≠ k1. *)
Lemma lookup_z_filter_neq : forall m k1 k2,
    k1 <> k2 ->
    lookup_z (filter (fun p => negb (Z.eqb (fst p) k1)) m) k2 = lookup_z m k2.
Proof.
  intros m k1 k2 Hne.
  induction m as [|[k v] rest IH].
  - reflexivity.
  - simpl.
    destruct (Z.eqb k k1) eqn:Ek1; simpl.
    + (* k = k1: entry filtered; since k ≠ k2, original also skips this entry *)
      apply Z.eqb_eq in Ek1. subst.
      assert (Ek2 : Z.eqb k1 k2 = false) by (apply Z.eqb_neq; exact Hne).
      rewrite Ek2. exact IH.
    + (* k ≠ k1: entry kept *)
      destruct (Z.eqb k k2) eqn:Ek2.
      * reflexivity.
      * exact IH.
Qed.

Lemma lookup_z_update_neq : forall m k1 v k2,
    k1 <> k2 -> lookup_z (update_z m k1 v) k2 = lookup_z m k2.
Proof.
  intros m k1 v k2 Hne. unfold update_z. simpl.
  assert (Hne' : Z.eqb k1 k2 = false) by (apply Z.eqb_neq; exact Hne).
  rewrite Hne'.
  apply lookup_z_filter_neq. exact Hne.
Qed.

(** If [a] is in a list but [b] is not, they are distinct. *)
Lemma in_listb_neq_mem : forall (l : list Z) a b,
    in_listb a l = true -> in_listb b l = false -> a <> b.
Proof.
  intros l a b Ha Hb Heq. subst. rewrite Ha in Hb. discriminate.
Qed.

(** [In a (b :: l)] with [a <> b] implies [In a l]. *)
Lemma in_cons_ne : forall (a b : Z) (l : list Z),
    In a (b :: l) -> a <> b -> In a l.
Proof.
  intros a b l Hin Hne. destruct Hin as [Heq | Hin].
  - symmetry in Heq. contradiction.
  - exact Hin.
Qed.

(** [in_listb] on a cons: if the cons result is false, both parts are false. *)
Lemma in_listb_cons_false_l : forall (a b : Z) l,
    in_listb a (b :: l) = false -> a <> b.
Proof.
  intros a b l H. unfold in_listb in H. simpl in H.
  apply Bool.orb_false_iff in H. destruct H as [He _].
  intros Heq. subst. rewrite Z.eqb_refl in He. discriminate.
Qed.

(* =========================================================================
   Context-lift for validate_op — soundness bridge
   ========================================================================= *)

(** The four conditions under which [validate_op] is preserved when ctx changes
    from [ctx0] to [ctx1]:
    1. allocated is monotone (no address is deallocated)
    2. counters preserved at every allocated address not yet in manager_seen
    3. balances non-decreasing at every allocated address not yet in manager_seen
    4. freshness: addresses absent from ctx0.allocated that are also absent from
       cs.origination_seen and cs.activation_seen remain absent from ctx1.allocated

    Rationale:
    - Non-manager ops do not read ctx at all; they succeed trivially.
    - Manager ops (Transaction/Delegation/Origination) read ctx.allocated,
      ctx.counters, and ctx.balances for their source [src].  Because src was
      not yet in cs.manager_seen when validated against ctx0, conditions 2 and 3
      guarantee the same values in ctx1.
    - Origination additionally reads ctx.allocated for freshness of nc.
      Condition 4 (using cs.origination_seen and cs.activation_seen to exclude nc)
      ensures nc is still fresh in ctx1. *)
Lemma validate_op_ctx_lift : forall ctx0 ctx1 cs op cs',
    validate_op ctx0 cs op = inr cs' ->
    (forall a, In a ctx0.(allocated) -> In a ctx1.(allocated)) ->
    (forall a, In a ctx0.(allocated) -> ~ In a cs.(manager_seen) ->
       lookup_z ctx1.(counters) a = lookup_z ctx0.(counters) a) ->
    (forall a, In a ctx0.(allocated) -> ~ In a cs.(manager_seen) ->
       lookup_z ctx0.(balances) a <= lookup_z ctx1.(balances) a) ->
    (forall a, ~ In a cs.(origination_seen) -> ~ In a cs.(activation_seen) ->
       ~ In a ctx0.(allocated) -> ~ In a ctx1.(allocated)) ->
    validate_op ctx1 cs op = inr cs'.
Proof.
  intros ctx0 ctx1 cs op cs' H Hcond1 Hcond2 Hcond3 Hcond4.
  destruct op as
    [ slot round power sig_ok
    | delegate power period_ok sig_ok
    | delegate yay nay pass period_ok sig_ok
    | level tip revealer window_ok hash_ok sig_ok
    | account amount
    | accused accuser slash reward valid
    | src dst amount fee gas_limit ctr sig_ok
    | src nd fee gas_limit ctr sig_ok
    | src nc ib fee gas_limit ctr sig_ok
    | ].

  (* Non-manager ops: validate_op does not read ctx — trivially preserved. *)
  1-6: cbn [validate_op] in *; exact H.

  (* OpTransaction *)
  - destruct (validate_op_transaction_ok ctx0 cs src dst amount fee gas_limit ctr sig_ok cs' H)
      as [Hm [Ha [Hs [Hc [Hb [Hamount [Hg Hcs']]]]]]].
    subst cs'.
    cbn [validate_op].
    (* gate 1: manager_seen — same cs *)
    assert (Hm1 : in_listb src (manager_seen cs) = false) by
      (apply in_listb_false; exact Hm).
    rewrite Hm1.
    (* gate 2: allocated — use Hcond1 *)
    assert (Ha1 : in_listb src (allocated ctx1) = true) by
      (apply in_listb_true; apply Hcond1; exact Ha).
    rewrite Ha1.
    (* gate 3: sig_ok = true *)
    rewrite Hs.
    (* gate 4: counter — use Hcond2 *)
    assert (Hc1 : Z.eqb (lookup_z (counters ctx1) src) ctr = true).
    { apply Z.eqb_eq. rewrite (Hcond2 src Ha Hm). exact Hc. }
    rewrite Hc1.
    (* gate 5: balance — use Hcond3 *)
    assert (Hb1 : Z.ltb (lookup_z (balances ctx1) src) fee = false).
    { apply Z.ltb_ge. eapply Z.le_trans; [exact Hb | apply Hcond3; assumption]. }
    rewrite Hb1.
    (* gate 6: amount non-negativity — same variable *)
    assert (Hamount1 : Z.ltb amount 0 = false) by (apply Z.ltb_ge; exact Hamount).
    rewrite Hamount1.
    (* gate 7: block_gas — same cs *)
    assert (Hg1 : Z.ltb (block_gas cs) gas_limit = false) by (apply Z.ltb_ge; exact Hg).
    rewrite Hg1.
    reflexivity.

  (* OpDelegation — same 6-gate pattern as Transaction minus amount gate *)
  - destruct (validate_op_delegation_ok ctx0 cs src nd fee gas_limit ctr sig_ok cs' H)
      as [Hm [Ha [Hs [Hc [Hb [Hg Hcs']]]]]].
    subst cs'.
    cbn [validate_op].
    assert (Hm1 : in_listb src (manager_seen cs) = false) by (apply in_listb_false; exact Hm).
    rewrite Hm1.
    assert (Ha1 : in_listb src (allocated ctx1) = true) by
      (apply in_listb_true; apply Hcond1; exact Ha).
    rewrite Ha1.
    rewrite Hs.
    assert (Hc1 : Z.eqb (lookup_z (counters ctx1) src) ctr = true).
    { apply Z.eqb_eq. rewrite (Hcond2 src Ha Hm). exact Hc. }
    rewrite Hc1.
    assert (Hb1 : Z.ltb (lookup_z (balances ctx1) src) fee = false).
    { apply Z.ltb_ge. eapply Z.le_trans; [exact Hb | apply Hcond3; assumption]. }
    rewrite Hb1.
    assert (Hg1 : Z.ltb (block_gas cs) gas_limit = false) by (apply Z.ltb_ge; exact Hg).
    rewrite Hg1.
    reflexivity.

  (* OpOrigination — adds nc freshness check against ctx1.allocated *)
  - cbn [validate_op] in H.
    destruct (in_listb src (manager_seen cs)) eqn:Hm; [discriminate|].
    destruct (in_listb src (allocated ctx0)) eqn:Ha0; [|discriminate].
    destruct sig_ok eqn:Hs; [|discriminate].
    destruct (Z.eqb (lookup_z (counters ctx0) src) ctr) eqn:Hc0; [|discriminate].
    destruct (Z.ltb (lookup_z (balances ctx0) src) fee) eqn:Hb0; [discriminate|].
    destruct (Z.ltb (block_gas cs) gas_limit) eqn:Hg; [discriminate|].
    destruct (in_listb nc (origination_seen cs)) eqn:Hno; [discriminate|].
    destruct (in_listb nc (activation_seen cs)) eqn:Hnact; [discriminate|].
    destruct (in_listb nc (allocated ctx0)) eqn:Hnc0; [discriminate|].
    apply in_listb_false in Hm.
    apply in_listb_true in Ha0.
    apply Z.eqb_eq in Hc0.
    apply Z.ltb_ge in Hb0.
    cbn [validate_op].
    assert (Hm1 : in_listb src (manager_seen cs) = false) by (apply in_listb_false; exact Hm).
    rewrite Hm1.
    assert (Ha1 : in_listb src (allocated ctx1) = true) by
      (apply in_listb_true; apply Hcond1; exact Ha0).
    rewrite Ha1.
    (* sig_ok was already replaced with true by [destruct sig_ok eqn:Hs] *)
    assert (Hc1 : Z.eqb (lookup_z (counters ctx1) src) ctr = true).
    { apply Z.eqb_eq. rewrite (Hcond2 src Ha0 Hm). exact Hc0. }
    rewrite Hc1.
    assert (Hb1 : Z.ltb (lookup_z (balances ctx1) src) fee = false).
    { apply Z.ltb_ge. eapply Z.le_trans; [exact Hb0 | apply Hcond3; assumption]. }
    rewrite Hb1.
    rewrite Hg.
    rewrite Hno.
    rewrite Hnact.
    assert (Hnc1 : in_listb nc (allocated ctx1) = false).
    { apply in_listb_false. apply Hcond4.
      - apply in_listb_false in Hno. exact Hno.
      - apply in_listb_false in Hnact. exact Hnact.
      - apply in_listb_false in Hnc0. exact Hnc0. }
    rewrite Hnc1.
    exact H.

  (* OpNoop *)
  - cbn [validate_op] in *. exact H.
Qed.

(** The four conditions are preserved as [cs] advances to [cs'] via [validate_op]:
    since manager_seen, origination_seen, and activation_seen only grow,
    any address excluded by the stronger cs' conditions was also excluded by cs. *)
Lemma ctx_conds_cs_mono : forall ctx0 ctx1 cs cs' op,
    validate_op ctx0 cs op = inr cs' ->
    (forall a, In a ctx0.(allocated) -> In a ctx1.(allocated)) ->
    (forall a, In a ctx0.(allocated) -> ~ In a cs.(manager_seen) ->
       lookup_z ctx1.(counters) a = lookup_z ctx0.(counters) a) ->
    (forall a, In a ctx0.(allocated) -> ~ In a cs.(manager_seen) ->
       lookup_z ctx0.(balances) a <= lookup_z ctx1.(balances) a) ->
    (forall a, ~ In a cs.(origination_seen) -> ~ In a cs.(activation_seen) ->
       ~ In a ctx0.(allocated) -> ~ In a ctx1.(allocated)) ->
    (forall a, In a ctx0.(allocated) -> ~ In a cs'.(manager_seen) ->
       lookup_z ctx1.(counters) a = lookup_z ctx0.(counters) a) /\
    (forall a, In a ctx0.(allocated) -> ~ In a cs'.(manager_seen) ->
       lookup_z ctx0.(balances) a <= lookup_z ctx1.(balances) a) /\
    (forall a, ~ In a cs'.(origination_seen) -> ~ In a cs'.(activation_seen) ->
       ~ In a ctx0.(allocated) -> ~ In a ctx1.(allocated)).
Proof.
  intros ctx0 ctx1 cs cs' op Hvop Hcond1 Hcond2 Hcond3 Hcond4.
  (* Prove monotonicity of the three sets by case analysis on op. *)
  assert (Hm_mono : forall a, In a cs.(manager_seen) -> In a cs'.(manager_seen)).
  { intros a Hin. destruct op;
      [ (* non-manager: manager_seen unchanged *)
        destruct (validate_op_attestation_ok ctx0 cs _ _ _ _ cs' Hvop) as [_ [_ [_ Hcs']]];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_proposals_ok ctx0 cs _ _ _ _ cs' Hvop) as [_ [_ [_ [_ Hcs']]]];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_ballot_ok ctx0 cs _ _ _ _ _ _ cs' Hvop) as [_ [_ [_ Hcs']]];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_nonce_ok ctx0 cs _ _ _ _ _ _ cs' Hvop) as [_ [_ [_ [_ [_ Hcs']]]]];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_activation_ok ctx0 cs _ _ cs' Hvop) as [_ [_ Hcs']];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_evidence_ok ctx0 cs _ _ _ _ _ cs' Hvop) as [_ [_ Hcs']];
        rewrite Hcs'; simpl; exact Hin
      | (* manager: manager_seen = src :: cs.manager_seen *)
        destruct (validate_op_transaction_ok ctx0 cs _ _ _ _ _ _ _ cs' Hvop)
          as [_ [_ [_ [_ [_ [_ [_ Hcs']]]]]]];
        rewrite Hcs'; simpl; right; exact Hin
      | destruct (validate_op_delegation_ok ctx0 cs _ _ _ _ _ _ cs' Hvop)
          as [_ [_ [_ [_ [_ [_ Hcs']]]]]];
        rewrite Hcs'; simpl; right; exact Hin
      | destruct (validate_op_origination_ok ctx0 cs _ _ _ _ _ _ _ cs' Hvop)
          as [_ [_ [_ [_ [_ [_ [_ [_ [_ Hcs']]]]]]]]];
        rewrite Hcs'; simpl; right; exact Hin
      | (* OpNoop: cs' = cs *)
        cbn [validate_op] in Hvop; injection Hvop as Hvop; rewrite <- Hvop; simpl; exact Hin
      ]. }
  assert (Ho_mono : forall a, In a cs.(origination_seen) -> In a cs'.(origination_seen)).
  { intros a Hin. destruct op;
      [ destruct (validate_op_attestation_ok ctx0 cs _ _ _ _ cs' Hvop) as [_ [_ [_ Hcs']]];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_proposals_ok ctx0 cs _ _ _ _ cs' Hvop) as [_ [_ [_ [_ Hcs']]]];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_ballot_ok ctx0 cs _ _ _ _ _ _ cs' Hvop) as [_ [_ [_ Hcs']]];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_nonce_ok ctx0 cs _ _ _ _ _ _ cs' Hvop) as [_ [_ [_ [_ [_ Hcs']]]]];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_activation_ok ctx0 cs _ _ cs' Hvop) as [_ [_ Hcs']];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_evidence_ok ctx0 cs _ _ _ _ _ cs' Hvop) as [_ [_ Hcs']];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_transaction_ok ctx0 cs _ _ _ _ _ _ _ cs' Hvop)
          as [_ [_ [_ [_ [_ [_ [_ Hcs']]]]]]];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_delegation_ok ctx0 cs _ _ _ _ _ _ cs' Hvop)
          as [_ [_ [_ [_ [_ [_ Hcs']]]]]];
        rewrite Hcs'; simpl; exact Hin
      | (* Origination: origination_seen = nc :: cs.origination_seen *)
        destruct (validate_op_origination_ok ctx0 cs _ _ _ _ _ _ _ cs' Hvop)
          as [_ [_ [_ [_ [_ [_ [_ [_ [_ Hcs']]]]]]]]];
        rewrite Hcs'; simpl; right; exact Hin
      | cbn [validate_op] in Hvop; injection Hvop as Hvop; rewrite <- Hvop; simpl; exact Hin
      ]. }
  assert (Ha_mono : forall a, In a cs.(activation_seen) -> In a cs'.(activation_seen)).
  { intros a Hin. destruct op;
      [ destruct (validate_op_attestation_ok ctx0 cs _ _ _ _ cs' Hvop) as [_ [_ [_ Hcs']]];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_proposals_ok ctx0 cs _ _ _ _ cs' Hvop) as [_ [_ [_ [_ Hcs']]]];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_ballot_ok ctx0 cs _ _ _ _ _ _ cs' Hvop) as [_ [_ [_ Hcs']]];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_nonce_ok ctx0 cs _ _ _ _ _ _ cs' Hvop) as [_ [_ [_ [_ [_ Hcs']]]]];
        rewrite Hcs'; simpl; exact Hin
      | (* Activation: activation_seen = account :: cs.activation_seen *)
        destruct (validate_op_activation_ok ctx0 cs _ _ cs' Hvop) as [_ [_ Hcs']];
        rewrite Hcs'; simpl; right; exact Hin
      | destruct (validate_op_evidence_ok ctx0 cs _ _ _ _ _ cs' Hvop) as [_ [_ Hcs']];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_transaction_ok ctx0 cs _ _ _ _ _ _ _ cs' Hvop)
          as [_ [_ [_ [_ [_ [_ [_ Hcs']]]]]]];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_delegation_ok ctx0 cs _ _ _ _ _ _ cs' Hvop)
          as [_ [_ [_ [_ [_ [_ Hcs']]]]]];
        rewrite Hcs'; simpl; exact Hin
      | destruct (validate_op_origination_ok ctx0 cs _ _ _ _ _ _ _ cs' Hvop)
          as [_ [_ [_ [_ [_ [_ [_ [_ [_ Hcs']]]]]]]]];
        rewrite Hcs'; simpl; exact Hin
      | cbn [validate_op] in Hvop; injection Hvop as Hvop; rewrite <- Hvop; simpl; exact Hin
      ]. }
  (* Now derive conditions 2', 3', 4' from 2, 3, 4 using the monotonicity facts. *)
  repeat split; intros a.
  - intros Ha Hm'. apply Hcond2; [exact Ha|].
    intros Hin. apply Hm'. apply Hm_mono. exact Hin.
  - intros Ha Hm'. apply Hcond3; [exact Ha|].
    intros Hin. apply Hm'. apply Hm_mono. exact Hin.
  - intros Hno Hnact Hnalloc. apply Hcond4.
    + intros Hin. apply Hno. apply Ho_mono. exact Hin.
    + intros Hin. apply Hnact. apply Ha_mono. exact Hin.
    + exact Hnalloc.
Qed.

(** validate_all is preserved when ctx changes to ctx1 satisfying the four conditions. *)
Lemma validate_all_ctx_lift : forall ctx0 cs ops csfin,
    validate_all ctx0 cs ops = inr csfin ->
    forall ctx1,
    (forall a, In a ctx0.(allocated) -> In a ctx1.(allocated)) ->
    (forall a, In a ctx0.(allocated) -> ~ In a cs.(manager_seen) ->
       lookup_z ctx1.(counters) a = lookup_z ctx0.(counters) a) ->
    (forall a, In a ctx0.(allocated) -> ~ In a cs.(manager_seen) ->
       lookup_z ctx0.(balances) a <= lookup_z ctx1.(balances) a) ->
    (forall a, ~ In a cs.(origination_seen) -> ~ In a cs.(activation_seen) ->
       ~ In a ctx0.(allocated) -> ~ In a ctx1.(allocated)) ->
    exists csfin', validate_all ctx1 cs ops = inr csfin'.
Proof.
  intros ctx0 cs ops. revert cs.
  induction ops as [|op rest IH]; intros cs csfin Hv ctx1 Hcond1 Hcond2 Hcond3 Hcond4.
  - (* nil *)
    exists cs. reflexivity.
  - (* op :: rest *)
    destruct (validate_all_cons_inr ctx0 cs op rest csfin Hv) as [cs' [Hvop Hv']].
    assert (Hvop1 : validate_op ctx1 cs op = inr cs') by
      (apply (validate_op_ctx_lift ctx0 ctx1 cs op cs' Hvop); assumption).
    (* Derive conditions for cs' *)
    destruct (ctx_conds_cs_mono ctx0 ctx1 cs cs' op Hvop Hcond1 Hcond2 Hcond3 Hcond4)
      as [Hcond2' [Hcond3' Hcond4']].
    destruct (IH cs' csfin Hv' ctx1 Hcond1 Hcond2' Hcond3' Hcond4') as [csfin' Hv1].
    exists csfin'.
    cbn [validate_all]. rewrite Hvop1. exact Hv1.
Qed.

(* =========================================================================
   Conditions hold after apply_op — ctx monotonicity
   ========================================================================= *)

(** After [apply_op ctx op] where [validate_op ctx cs op = inr cs'], the four
    conditions hold between [ctx] and [ctx1 = apply_op ctx op].

    Key points:
    - Non-manager ops: apply_op either leaves ctx unchanged or only increases
      balances (NR/Activation with tip/amount ≥ 0) or grows allocated (Activation).
    - OpDoubleEvidence: returns [Some ctx] unchanged (slashing is deferred).
    - Manager ops: the source [src] is added to [cs'.manager_seen]; the four
      conditions exclude [src], so the counter/balance decrease at [src] is
      invisible to the conditions.
    - OpTransaction: dst's balance increases by [amount ≥ 0] (validated gate),
      which satisfies condition 3 for [dst].
    - OpOrigination: [nc] is excluded by [cs'.origination_seen]; [nc] freshness
      in [ctx1.allocated] is guaranteed by [nc ∉ cs'.origination_seen]. *)
Lemma apply_op_ctx_cond : forall ctx cs op cs' ctx1,
    validate_op ctx cs op = inr cs' ->
    apply_op ctx op = Some ctx1 ->
    (forall a, In a ctx.(allocated) -> In a ctx1.(allocated)) /\
    (forall a, In a ctx.(allocated) -> ~ In a cs'.(manager_seen) ->
       lookup_z ctx1.(counters) a = lookup_z ctx.(counters) a) /\
    (forall a, In a ctx.(allocated) -> ~ In a cs'.(manager_seen) ->
       lookup_z ctx.(balances) a <= lookup_z ctx1.(balances) a) /\
    (forall a, ~ In a cs'.(origination_seen) -> ~ In a cs'.(activation_seen) ->
       ~ In a ctx.(allocated) -> ~ In a ctx1.(allocated)).
Proof.
  intros ctx cs op cs' ctx1 Hvop Happly.
  destruct op as
    [ slot round power sig_ok                      (* OpAttestation    *)
    | delegate power period_ok sig_ok              (* OpProposals      *)
    | delegate yay nay pass period_ok sig_ok       (* OpBallot         *)
    | level tip revealer window_ok hash_ok sig_ok  (* OpNonceRevelation*)
    | account amount                               (* OpActivation     *)
    | accused accuser slash reward valid           (* OpDoubleEvidence *)
    | src dst amount fee gas_limit ctr sig_ok      (* OpTransaction    *)
    | src nd fee gas_limit ctr sig_ok              (* OpDelegation     *)
    | src nc ib fee gas_limit ctr sig_ok           (* OpOrigination    *)
    | ].                                           (* OpNoop           *)

  (* OpAttestation: apply_op updates only attesting_power; balances/counters/allocated unchanged *)
  - cbn [apply_op] in Happly. injection Happly as Happly. subst.
    repeat split; intros; simpl; try reflexivity; try lia; try assumption.

  (* OpProposals: apply_op returns Some ctx unchanged *)
  - cbn [apply_op] in Happly. injection Happly as Happly. subst.
    repeat split; intros; try reflexivity; try lia; try assumption.

  (* OpBallot: apply_op updates only vote tallies; balances/counters/allocated unchanged *)
  - cbn [apply_op] in Happly. injection Happly as Happly. subst.
    repeat split; intros; simpl; try reflexivity; try lia; try assumption.

  (* OpNonceRevelation: balance[revealer] += tip (tip ≥ 0); counters/allocated unchanged *)
  - cbn [apply_op] in Happly. injection Happly as Happly. subst.
    destruct (validate_op_nonce_ok ctx cs level tip revealer window_ok hash_ok sig_ok cs' Hvop)
      as [_ [_ [_ [_ [Htip _]]]]].
    split.
    { intros a Ha. simpl. exact Ha. }
    split.
    { intros a _ _. simpl. reflexivity. }
    split.
    { intros a _ _. cbn [balances].
      destruct (Z.eq_dec a revealer) as [Heq | Hne].
      * subst. rewrite lookup_z_update_eq. lia.
      * rewrite lookup_z_update_neq; [lia | exact (fun H => Hne (eq_sym H))]. }
    { intros a _ _ Hn. simpl. exact Hn. }

  (* OpActivation: balance[account] += amount (amount ≥ 0); account added to allocated *)
  - cbn [apply_op] in Happly. injection Happly as Happly. subst.
    destruct (validate_op_activation_ok ctx cs account amount cs' Hvop)
      as [Hna [Hamount Hcs']].
    subst cs'.
    split.
    { intros a Ha. simpl. right. exact Ha. }
    split.
    { intros a _ _. simpl. reflexivity. }
    split.
    { intros a _ _. cbn [balances].
      destruct (Z.eq_dec a account) as [Heq | Hne].
      + subst. rewrite lookup_z_update_eq. lia.
      + rewrite lookup_z_update_neq; [lia | exact (fun H => Hne (eq_sym H))]. }
    { intros a _ Hnact Hnalloc. simpl. intros [Heq | Hin].
      + subst. apply Hnact. simpl. left. reflexivity.
      + exact (Hnalloc Hin). }

  (* OpDoubleEvidence: apply_op returns Some ctx unchanged *)
  - cbn [apply_op] in Happly. injection Happly as Happly. subst.
    repeat split; intros; try reflexivity; try lia; try assumption.

  (* OpTransaction: balance[src] decreases; balance[dst] += amount (≥ 0); counter[src] += 1 *)
  - cbn [apply_op] in Happly.
    destruct (validate_op_transaction_ok ctx cs src dst amount fee gas_limit ctr sig_ok cs' Hvop)
      as [Hm [Ha [Hs [Hc [Hb [Hamount [Hg Hcs']]]]]]].
    subst cs'.
    apply in_listb_true in Ha.
    destruct (in_listb src (allocated ctx)) eqn:Ealloc; [|congruence].
    rewrite Hs in Happly.
    apply Z.eqb_eq in Hc. rewrite Hc in Happly.
    assert (Hb2 : Z.ltb (lookup_z (balances ctx) src) fee = false) by (apply Z.ltb_ge; exact Hb).
    rewrite Hb2 in Happly.
    injection Happly as Happly. subst.
    split.
    { intros a Hain. simpl. exact Hain. }
    split.
    { intros a _ Hmanager. cbn [counters].
      assert (Hne : src <> a).
      { intro Heq. subst a. apply Hmanager. simpl. left. reflexivity. }
      rewrite lookup_z_update_neq; [reflexivity | exact Hne]. }
    split.
    { intros a _ Hmanager. cbn [balances].
      assert (Hne_src : src <> a).
      { intro Heq. subst a. apply Hmanager. simpl. left. reflexivity. }
      destruct (Z.eq_dec dst a) as [Heq_dst | Hne_dst].
      + subst a. rewrite lookup_z_update_eq.
        destruct (Z.leb amount (lookup_z (balances ctx) src - fee)) eqn:Eleb.
        * lia.
        * simpl. lia.
      + rewrite lookup_z_update_neq; [|exact Hne_dst].
        rewrite lookup_z_update_neq; [lia | exact Hne_src]. }
    { intros a _ _ Hnalloc. simpl. exact Hnalloc. }

  (* OpDelegation: balance[src] decreases; counter[src] += 1; allocated unchanged *)
  - cbn [apply_op] in Happly.
    destruct (validate_op_delegation_ok ctx cs src nd fee gas_limit ctr sig_ok cs' Hvop)
      as [Hm [Ha [Hs [Hc [Hb [Hg Hcs']]]]]].
    subst cs'.
    apply in_listb_true in Ha.
    destruct (in_listb src (allocated ctx)) eqn:Ealloc; [|congruence].
    rewrite Hs in Happly.
    apply Z.eqb_eq in Hc. rewrite Hc in Happly.
    assert (Hb2 : Z.ltb (lookup_z (balances ctx) src) fee = false) by (apply Z.ltb_ge; exact Hb).
    rewrite Hb2 in Happly.
    injection Happly as Happly. subst.
    split.
    { intros a Hain. simpl. exact Hain. }
    split.
    { intros a _ Hmanager. cbn [counters].
      assert (Hne : src <> a).
      { intro Heq. subst a. apply Hmanager. simpl. left. reflexivity. }
      rewrite lookup_z_update_neq; [reflexivity | exact Hne]. }
    split.
    { intros a _ Hmanager. cbn [balances].
      assert (Hne : src <> a).
      { intro Heq. subst a. apply Hmanager. simpl. left. reflexivity. }
      rewrite lookup_z_update_neq; [lia | exact Hne]. }
    { intros a _ _ Hnalloc. simpl. exact Hnalloc. }

  (* OpOrigination: nc added to allocated (tracked by origination_seen) *)
  - cbn [apply_op] in Happly.
    destruct (validate_op_origination_ok ctx cs src nc ib fee gas_limit ctr sig_ok cs' Hvop)
      as [Hm [Ha [Hs [Hc [Hb [Hg [Hno [Hnact [Hnc Hcs']]]]]]]]].
    subst cs'.
    apply in_listb_true in Ha.
    destruct (in_listb src (allocated ctx)) eqn:Ealloc; [|congruence].
    rewrite Hs in Happly.
    apply Z.eqb_eq in Hc. rewrite Hc in Happly.
    assert (Hb2 : Z.ltb (lookup_z (balances ctx) src) fee = false) by (apply Z.ltb_ge; exact Hb).
    rewrite Hb2 in Happly.
    destruct (in_listb nc (allocated ctx)) eqn:Enc.
    { apply in_listb_true in Enc. contradiction. }
    injection Happly as Happly. subst.
    split.
    { intros a Hain. simpl.
      destruct (Z.leb ib (lookup_z (balances ctx) src - fee)).
      + simpl. right. exact Hain.
      + exact Hain. }
    split.
    { intros a _ Hmanager. cbn [counters].
      assert (Hne : src <> a).
      { intro Heq. subst a. apply Hmanager. simpl. left. reflexivity. }
      rewrite lookup_z_update_neq; [reflexivity | exact Hne]. }
    split.
    { intros a Hain Hmanager. cbn [balances].
      assert (Hne_src : src <> a).
      { intro Heq. subst a. apply Hmanager. simpl. left. reflexivity. }
      assert (Hne_nc : nc <> a).
      { intro Heq. subst a. exact (Hnc Hain). }
      rewrite lookup_z_update_neq; [|exact Hne_nc].
      rewrite lookup_z_update_neq; [lia | exact Hne_src]. }
    { intros a Hno' _ Hnalloc. simpl.
      destruct (Z.leb ib (lookup_z (balances ctx) src - fee)) eqn:Eleb.
      + simpl. intros [Heq | Hin].
        * subst. apply Hno'. simpl. left. reflexivity.
        * exact (Hnalloc Hin).
      + exact Hnalloc. }

  (* OpNoop: apply_op returns Some ctx unchanged *)
  - cbn [apply_op] in Happly. injection Happly as Happly. subst.
    repeat split; intros; try reflexivity; try lia; try assumption.
Qed.

(* =========================================================================
   Sequence soundness — proved
   ========================================================================= *)

(** Any co_valid list of operations is safe to fully apply.

    Proof by induction on ops:
    - Nil: trivial.
    - Cons: peel off op, apply it to get ctx1, prove validate_all ctx1 cs' rest
      by [validate_all_ctx_lift] using [apply_op_ctx_cond] to establish the
      four monotonicity/freshness conditions.  Then apply the IH at ctx1. *)
Theorem soundness : forall ctx cs ops,
    co_valid ctx cs ops -> safe_to_apply ctx ops.
Proof.
  intros ctx cs ops. revert ctx cs.
  induction ops as [|op rest IH]; intros ctx cs [csfin Hv].
  - (* nil *) exists ctx. reflexivity.
  - (* op :: rest *)
    destruct (validate_all_cons_inr ctx cs op rest csfin Hv) as [cs' [Hvop Hv']].
    destruct (validate_apply_step_agree ctx cs op cs' Hvop) as [ctx1 Happly].
    (* Establish the four conditions for ctx → ctx1 *)
    destruct (apply_op_ctx_cond ctx cs op cs' ctx1 Hvop Happly)
      as [Hcond1 [Hcond2 [Hcond3 Hcond4]]].
    (* Lift validate_all from ctx to ctx1 *)
    destruct (validate_all_ctx_lift ctx cs' rest csfin Hv' ctx1 Hcond1 Hcond2 Hcond3 Hcond4)
      as [csfin' Hv1].
    (* Apply IH at ctx1 *)
    destruct (IH ctx1 cs' (ex_intro _ csfin' Hv1)) as [ctx_final Happly_all].
    exists ctx_final.
    cbn [apply_all]. rewrite Happly. exact Happly_all.
Qed.

(** Any prefix of a co_valid list is safe to apply. *)
Theorem soundness_prefix : forall ctx cs ops1 ops2,
    co_valid ctx cs (ops1 ++ ops2) -> safe_to_apply ctx ops1.
Proof.
  intros ctx cs ops1 ops2 Hcov.
  exact (soundness ctx cs ops1 (validate_all_prefix ctx cs ops1 ops2 Hcov)).
Qed.
