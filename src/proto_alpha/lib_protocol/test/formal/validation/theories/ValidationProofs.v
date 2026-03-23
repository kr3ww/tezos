(** ValidationProofs — Machine-checked proofs of the validation safety
    properties.

    Main theorems:
      1. [validate_op_apply_op]     — a validated operation always applies
      2. [validate_all_apply_all]   — a validated list always applies, and
                                      produces the same final context
      3. [co_valid_apply_all]       — corollary: validated list produces some
                                      final context
      4. [validate_all_distinct_sources] — 1M lemma (informative)

    Zero [Admitted]. *)

From Stdlib Require Import ZArith List Bool Permutation Lia.
From ValidationSpec Require Import ValidationTypes ValidationSemantics.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   §1  Solvability guarantees stage-1 apply succeeds
   ========================================================================= *)

Lemma manager_solvable_stage1_ok :
  forall ctx src ctr fee gas,
    solvable ctx src ctr fee gas = true ->
    exists ctx', stage1_apply ctx src fee gas = Some ctx'.
Proof.
  intros ctx src ctr fee gas Hsol.
  unfold solvable in Hsol.
  apply andb_prop in Hsol as [H3 Hgas_le].
  apply andb_prop in H3 as [H2 Hgas_pos].
  apply andb_prop in H2 as [Hctr Hfee].
  apply Z.leb_le in Hfee.
  apply Z.ltb_lt in Hgas_pos.
  apply Z.leb_le in Hgas_le.
  unfold stage1_apply. cbv zeta.
  assert (Hcond : (ctx.(balance) src - fee <? Z.zero) ||
                  (ctx.(block_gas_remaining) - gas <? Z.zero) = false).
  { apply Bool.orb_false_intro.
    - (* 0 <= balance - fee because fee <= balance *)
      apply Z.ltb_ge. change Z.zero with 0. lia.
    - (* 0 <= block_gas - gas because gas <= block_gas *)
      apply Z.ltb_ge. change Z.zero with 0. lia. }
  rewrite Hcond. simpl. eexists. reflexivity.
Qed.

(* =========================================================================
   §2  A validated operation always applies
   ========================================================================= *)

(** If [validate_op] succeeds, [apply_op] also succeeds. *)
Lemma validate_op_apply_op :
  forall ctx cs op cs',
    validate_op ctx cs op = Some cs' ->
    exists ctx', apply_op ctx op = Some ctx'.
Proof.
  intros ctx cs op cs' Hval.
  unfold validate_op in Hval.
  destruct (no_conflict cs op) eqn:Hnc; [|discriminate].
  destruct op as [src ctr fee gas | slot lvl r | src | h |].
  - (* Op_manager: need solvability *)
    destruct (solvable ctx src ctr fee gas) eqn:Hsol; [|discriminate].
    simpl. eapply manager_solvable_stage1_ok. exact Hsol.
  - (* Op_consensus: apply_op = Some ctx *)
    exists ctx. reflexivity.
  - (* Op_voting: apply_op = Some ctx *)
    exists ctx. reflexivity.
  - (* Op_anonymous: apply_op = Some ctx *)
    exists ctx. reflexivity.
  - (* Op_noop: apply_op = Some ctx *)
    exists ctx. reflexivity.
Qed.

(* =========================================================================
   §3  A validated list applies and produces the same final context
   ========================================================================= *)

(** The fundamental soundness theorem: [validate_all] and [apply_all] agree.
    Because [validate_all] threads the context through [apply_op] in lock-step
    with [apply_all], the proof is a straightforward induction. *)
Theorem validate_all_apply_all :
  forall ops ctx cs cs' ctx',
    validate_all ctx cs ops = Some (cs', ctx') ->
    apply_all ops ctx = Some ctx'.
Proof.
  induction ops as [| op rest IH]; intros ctx cs cs' ctx' Hval.
  - (* Empty list *)
    simpl in Hval. injection Hval as _ Heq. subst ctx'. reflexivity.
  - (* op :: rest *)
    simpl in Hval.
    destruct (validate_op ctx cs op) eqn:Hvop; [|discriminate].
    destruct (apply_op ctx op) eqn:Haop; [|discriminate].
    simpl. rewrite Haop.
    eapply IH. exact Hval.
Qed.

(** Corollary: a validated list produces *some* final context. *)
Corollary co_valid_apply_all :
  forall ops ctx cs cs' ctx',
    validate_all ctx cs ops = Some (cs', ctx') ->
    exists ctx_f, apply_all ops ctx = Some ctx_f.
Proof.
  intros ops ctx cs cs' ctx' Hval.
  eexists. eapply validate_all_apply_all. exact Hval.
Qed.

(** Permutation corollary: any permuted list that also validates applies. *)
Corollary co_valid_permutation :
  forall ctx cs ops' cs'' ctx'',
    validate_all ctx cs ops' = Some (cs'', ctx'') ->
    exists ctx_f, apply_all ops' ctx = Some ctx_f.
Proof.
  intros ctx cs ops' cs'' ctx'' Hval.
  eexists. eapply validate_all_apply_all. exact Hval.
Qed.

(* =========================================================================
   §4  1M restriction: distinct sources in a validated list
   ========================================================================= *)

(** All manager ops in a list validated after [src] was recorded have a
    different source — enforcing the one-operation-per-manager constraint. *)
Lemma validate_all_distinct_sources :
  forall ops ctx cs_after cs_final ctx_final src,
    cs_after.(manager_seen) src = true ->
    validate_all ctx cs_after ops = Some (cs_final, ctx_final) ->
    forall src2 ctr2 fee2 gas2,
      In (Op_manager src2 ctr2 fee2 gas2) ops ->
      address_eqb src2 src = false.
Proof.
  induction ops as [| op rest IH];
    intros ctx cs_after cs_final ctx_final src Hseen Hval src2 ctr2 fee2 gas2 Hin.
  - (* Empty list: no members *)
    inversion Hin.
  - (* op :: rest *)
    simpl in Hval.
    destruct (validate_op ctx cs_after op) eqn:Hvop; [|discriminate].
    destruct (apply_op ctx op) eqn:Haop; [|discriminate].
    destruct Hin as [Heq | Hin].
    + (* op = Op_manager src2 ctr2 fee2 gas2 *)
      rewrite Heq in Hvop.
      unfold validate_op in Hvop.
      destruct (no_conflict cs_after (Op_manager src2 ctr2 fee2 gas2)) eqn:Hnc;
        [|discriminate].
      (* no_conflict = true => manager_seen cs_after src2 = false *)
      simpl in Hnc. apply Bool.negb_true_iff in Hnc.
      (* If src2 = src, then manager_seen cs_after src2 = true (by Hseen), contradiction *)
      destruct (address_eqb src2 src) eqn:Heqb.
      * exfalso. apply address_eqb_eq in Heqb. subst src2.
        rewrite Hseen in Hnc. discriminate.
      * reflexivity.
    + (* op in rest: src is still seen in c0 (record_op only adds) *)
      eapply IH with (cs_after := c); [| exact Hval | exact Hin].
      (* Show c.(manager_seen) src = true *)
      unfold validate_op in Hvop.
      destruct (no_conflict cs_after op) eqn:Hnc2; [|discriminate].
      destruct op as [src' ctr' fee' gas' | | | |];
        try (destruct (solvable _ _ _ _ _) eqn:Hsol; [|discriminate]);
        injection Hvop as <-;
        simpl; unfold record_op; simpl.
      * (* Op_manager src': c.(manager_seen) src = address_eqb src src' || cs_after.(manager_seen) src *)
        rewrite Hseen. apply Bool.orb_true_r.
      * (* Op_consensus: c.(manager_seen) = cs_after.(manager_seen) *)
        exact Hseen.
      * (* Op_voting: c.(manager_seen) = cs_after.(manager_seen) *)
        exact Hseen.
      * (* Op_anonymous: c.(manager_seen) = cs_after.(manager_seen) *)
        exact Hseen.
      * (* Op_noop: c = cs_after *)
        exact Hseen.
Qed.
