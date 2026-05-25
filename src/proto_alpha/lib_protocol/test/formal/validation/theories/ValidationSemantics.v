(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** ValidationSemantics — Semantic properties of validate_op / apply_op.

    Architectural split (mirroring ValidationTypes):
      validate_op ctx cs op : vres conflict_state  — reads ctx, writes cs
      apply_op    ctx op    : option context        — reads/writes ctx

    Characterises:
    - Conflict conditions: exactly when each op kind triggers a conflict error
      (validate_op reads cs for conflict detection).
    - State-extension theorems: which cs field is updated on validate_op success.
    - Accounting theorems split by function:
        validate_op → cs changes (block_gas consumed for manager ops)
        apply_op    → ctx changes (balances, counters, attesting_power, vote tallies)
    - Structural properties: validate_all / apply_all on nil and append.
*)

From ValidationSpec Require Import ValidationTypes ValidationProofs.
From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   Conflict characterisation — one iff theorem per op kind
   ========================================================================= *)

(** Attestation: ConsensusConflict iff (slot, round) already in consensus_seen. *)
Theorem validate_op_attestation_conflict_iff : forall ctx cs slot round power sig_ok,
    validate_op ctx cs (OpAttestation slot round power sig_ok) = inl (ConsensusConflict slot)
    <-> In (slot, round) cs.(consensus_seen).
Proof.
  intros ctx cs slot round power sig_ok. cbn [validate_op].
  destruct (existsb (slotround_eqb (slot, round)) cs.(consensus_seen)) eqn:He.
  - apply slotround_eqb_iff in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply slotround_eqb_false_iff in He.
    split.
    + destruct (negb sig_ok); [discriminate|].
      destruct (Z.leb power 0); [discriminate|].
      discriminate.
    + intros H. exfalso. exact (He H).
Qed.

(** Proposals: ProposalsConflict iff delegate already in proposals_seen. *)
Theorem validate_op_proposals_conflict_iff : forall ctx cs delegate power period_ok sig_ok,
    validate_op ctx cs (OpProposals delegate power period_ok sig_ok)
      = inl (ProposalsConflict delegate)
    <-> In delegate cs.(proposals_seen).
Proof.
  intros ctx cs delegate power period_ok sig_ok. cbn [validate_op].
  destruct (in_listb delegate cs.(proposals_seen)) eqn:He.
  - apply in_listb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply in_listb_false in He.
    split.
    + destruct (negb period_ok); [discriminate|].
      destruct (Z.leb power 0); [discriminate|].
      destruct (negb sig_ok); [discriminate|].
      discriminate.
    + intros H. exfalso. exact (He H).
Qed.

(** Ballot: BallotConflict iff delegate already in ballots_seen. *)
Theorem validate_op_ballot_conflict_iff : forall ctx cs delegate yay nay pass period_ok sig_ok,
    validate_op ctx cs (OpBallot delegate yay nay pass period_ok sig_ok)
      = inl (BallotConflict delegate)
    <-> In delegate cs.(ballots_seen).
Proof.
  intros ctx cs delegate yay nay pass period_ok sig_ok. cbn [validate_op].
  destruct (in_listb delegate cs.(ballots_seen)) eqn:He.
  - apply in_listb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply in_listb_false in He.
    split.
    + destruct (negb period_ok); [discriminate|].
      destruct (negb sig_ok); [discriminate|].
      discriminate.
    + intros H. exfalso. exact (He H).
Qed.

(** Nonce revelation: NonceConflict iff level already in nonces_seen. *)
Theorem validate_op_nonce_conflict_iff : forall ctx cs level tip revealer window_ok hash_ok sig_ok,
    validate_op ctx cs (OpNonceRevelation level tip revealer window_ok hash_ok sig_ok)
      = inl (NonceConflict level)
    <-> In level cs.(nonces_seen).
Proof.
  intros ctx cs level tip revealer window_ok hash_ok sig_ok. cbn [validate_op].
  destruct (in_listb level cs.(nonces_seen)) eqn:He.
  - apply in_listb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply in_listb_false in He.
    split.
    + destruct (negb window_ok); [discriminate|].
      destruct (negb hash_ok); [discriminate|].
      destruct (negb sig_ok); [discriminate|].
      destruct (Z.ltb tip 0); [discriminate|].
      discriminate.
    + intros H. exfalso. exact (He H).
Qed.

(** Activation: ActivationConflict iff account already in activation_seen. *)
Theorem validate_op_activation_conflict_iff : forall ctx cs account amount,
    validate_op ctx cs (OpActivation account amount) = inl (ActivationConflict account)
    <-> In account cs.(activation_seen).
Proof.
  intros ctx cs account amount. cbn [validate_op].
  destruct (in_listb account cs.(activation_seen)) eqn:He.
  - apply in_listb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply in_listb_false in He.
    split.
    + destruct (Z.ltb amount 0); discriminate.
    + intros H. exfalso. exact (He H).
Qed.

(** Double evidence: EvidenceConflict iff accused already in denounced_seen. *)
Theorem validate_op_evidence_conflict_iff : forall ctx cs accused accuser slash reward valid,
    validate_op ctx cs (OpDoubleEvidence accused accuser slash reward valid)
      = inl (EvidenceConflict accused)
    <-> In accused cs.(denounced_seen).
Proof.
  intros ctx cs accused accuser slash reward valid. cbn [validate_op].
  destruct (in_listb accused cs.(denounced_seen)) eqn:He.
  - apply in_listb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply in_listb_false in He.
    split.
    + destruct (negb valid); [discriminate|]. discriminate.
    + intros H. exfalso. exact (He H).
Qed.

(** Transaction: ManagerConflict iff src already in manager_seen. *)
Theorem validate_op_transaction_conflict_iff :
    forall ctx cs src dst amount fee gas_limit ctr sig_ok,
    validate_op ctx cs (OpTransaction src dst amount fee gas_limit ctr sig_ok)
      = inl (ManagerConflict src)
    <-> In src cs.(manager_seen).
Proof.
  intros ctx cs src dst amount fee gas_limit ctr sig_ok. cbn [validate_op].
  destruct (in_listb src cs.(manager_seen)) eqn:He.
  - apply in_listb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply in_listb_false in He.
    split.
    + destruct (negb (in_listb src ctx.(allocated))); [discriminate|].
      destruct (negb sig_ok); [discriminate|].
      destruct (negb (Z.eqb (lookup_z ctx.(counters) src) ctr)); [discriminate|].
      destruct (Z.ltb (lookup_z ctx.(balances) src) fee); [discriminate|].
      destruct (Z.ltb amount 0); [discriminate|].
      destruct (Z.ltb cs.(block_gas) gas_limit); [discriminate|].
      discriminate.
    + intros H. exfalso. exact (He H).
Qed.

(** Delegation: ManagerConflict iff src already in manager_seen. *)
Theorem validate_op_delegation_conflict_iff :
    forall ctx cs src new_delegate fee gas_limit ctr sig_ok,
    validate_op ctx cs (OpDelegation src new_delegate fee gas_limit ctr sig_ok)
      = inl (ManagerConflict src)
    <-> In src cs.(manager_seen).
Proof.
  intros ctx cs src new_delegate fee gas_limit ctr sig_ok. cbn [validate_op].
  destruct (in_listb src cs.(manager_seen)) eqn:He.
  - apply in_listb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply in_listb_false in He.
    split.
    + destruct (negb (in_listb src ctx.(allocated))); [discriminate|].
      destruct (negb sig_ok); [discriminate|].
      destruct (negb (Z.eqb (lookup_z ctx.(counters) src) ctr)); [discriminate|].
      destruct (Z.ltb (lookup_z ctx.(balances) src) fee); [discriminate|].
      destruct (Z.ltb cs.(block_gas) gas_limit); [discriminate|].
      discriminate.
    + intros H. exfalso. exact (He H).
Qed.

(** Origination: ManagerConflict iff src already in manager_seen. *)
Theorem validate_op_origination_conflict_iff :
    forall ctx cs src nc ib fee gas_limit ctr sig_ok,
    validate_op ctx cs (OpOrigination src nc ib fee gas_limit ctr sig_ok)
      = inl (ManagerConflict src)
    <-> In src cs.(manager_seen).
Proof.
  intros ctx cs src nc ib fee gas_limit ctr sig_ok. cbn [validate_op].
  destruct (in_listb src cs.(manager_seen)) eqn:He.
  - apply in_listb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply in_listb_false in He.
    split.
    + destruct (negb (in_listb src ctx.(allocated))); [discriminate|].
      destruct (negb sig_ok); [discriminate|].
      destruct (negb (Z.eqb (lookup_z ctx.(counters) src) ctr)); [discriminate|].
      destruct (Z.ltb (lookup_z ctx.(balances) src) fee); [discriminate|].
      destruct (Z.ltb cs.(block_gas) gas_limit); [discriminate|].
      destruct (in_listb nc cs.(origination_seen)); [discriminate|].
      destruct (in_listb nc cs.(activation_seen)); [discriminate|].
      destruct (in_listb nc ctx.(allocated)); [discriminate|].
      discriminate.
    + intros H. exfalso. exact (He H).
Qed.

(* =========================================================================
   State-extension theorems — which cs field is updated on validate_op success
   ========================================================================= *)

Theorem validate_op_attestation_extends : forall ctx cs slot round power sig_ok cs',
    validate_op ctx cs (OpAttestation slot round power sig_ok) = inr cs' ->
    cs'.(consensus_seen) = (slot, round) :: cs.(consensus_seen).
Proof.
  intros ctx cs slot round power sig_ok cs' H.
  destruct (validate_op_attestation_ok ctx cs slot round power sig_ok cs' H)
    as [_ [_ [_ Hcs']]].
  rewrite Hcs'. reflexivity.
Qed.

Theorem validate_op_proposals_extends : forall ctx cs delegate power period_ok sig_ok cs',
    validate_op ctx cs (OpProposals delegate power period_ok sig_ok) = inr cs' ->
    cs'.(proposals_seen) = delegate :: cs.(proposals_seen).
Proof.
  intros ctx cs delegate power period_ok sig_ok cs' H.
  destruct (validate_op_proposals_ok ctx cs delegate power period_ok sig_ok cs' H)
    as [_ [_ [_ [_ Hcs']]]].
  rewrite Hcs'. reflexivity.
Qed.

Theorem validate_op_ballot_extends : forall ctx cs delegate yay nay pass period_ok sig_ok cs',
    validate_op ctx cs (OpBallot delegate yay nay pass period_ok sig_ok) = inr cs' ->
    cs'.(ballots_seen) = delegate :: cs.(ballots_seen).
Proof.
  intros ctx cs delegate yay nay pass period_ok sig_ok cs' H.
  destruct (validate_op_ballot_ok ctx cs delegate yay nay pass period_ok sig_ok cs' H)
    as [_ [_ [_ Hcs']]].
  rewrite Hcs'. reflexivity.
Qed.

Theorem validate_op_nonce_extends : forall ctx cs level tip revealer window_ok hash_ok sig_ok cs',
    validate_op ctx cs (OpNonceRevelation level tip revealer window_ok hash_ok sig_ok) = inr cs' ->
    cs'.(nonces_seen) = level :: cs.(nonces_seen).
Proof.
  intros ctx cs level tip revealer window_ok hash_ok sig_ok cs' H.
  destruct (validate_op_nonce_ok ctx cs level tip revealer window_ok hash_ok sig_ok cs' H)
    as [_ [_ [_ [_ [_ Hcs']]]]].
  rewrite Hcs'. reflexivity.
Qed.

Theorem validate_op_activation_extends : forall ctx cs account amount cs',
    validate_op ctx cs (OpActivation account amount) = inr cs' ->
    cs'.(activation_seen) = account :: cs.(activation_seen).
Proof.
  intros ctx cs account amount cs' H.
  destruct (validate_op_activation_ok ctx cs account amount cs' H)
    as [_ [_ Hcs']].
  rewrite Hcs'. reflexivity.
Qed.

Theorem validate_op_evidence_extends : forall ctx cs accused accuser slash reward valid cs',
    validate_op ctx cs (OpDoubleEvidence accused accuser slash reward valid) = inr cs' ->
    cs'.(denounced_seen) = accused :: cs.(denounced_seen).
Proof.
  intros ctx cs accused accuser slash reward valid cs' H.
  destruct (validate_op_evidence_ok ctx cs accused accuser slash reward valid cs' H)
    as [_ [_ Hcs']].
  rewrite Hcs'. reflexivity.
Qed.

Theorem validate_op_transaction_extends : forall ctx cs src dst amount fee gas_limit ctr sig_ok cs',
    validate_op ctx cs (OpTransaction src dst amount fee gas_limit ctr sig_ok) = inr cs' ->
    cs'.(manager_seen) = src :: cs.(manager_seen).
Proof.
  intros ctx cs src dst amount fee gas_limit ctr sig_ok cs' H.
  destruct (validate_op_transaction_ok ctx cs src dst amount fee gas_limit ctr sig_ok cs' H)
    as [_ [_ [_ [_ [_ [_ [_ Hcs']]]]]]].
  rewrite Hcs'. reflexivity.
Qed.

Theorem validate_op_delegation_extends : forall ctx cs src nd fee gas_limit ctr sig_ok cs',
    validate_op ctx cs (OpDelegation src nd fee gas_limit ctr sig_ok) = inr cs' ->
    cs'.(manager_seen) = src :: cs.(manager_seen).
Proof.
  intros ctx cs src nd fee gas_limit ctr sig_ok cs' H.
  destruct (validate_op_delegation_ok ctx cs src nd fee gas_limit ctr sig_ok cs' H)
    as [_ [_ [_ [_ [_ [_ Hcs']]]]]].
  rewrite Hcs'. reflexivity.
Qed.

Theorem validate_op_origination_extends : forall ctx cs src nc ib fee gas_limit ctr sig_ok cs',
    validate_op ctx cs (OpOrigination src nc ib fee gas_limit ctr sig_ok) = inr cs' ->
    cs'.(manager_seen) = src :: cs.(manager_seen).
Proof.
  intros ctx cs src nc ib fee gas_limit ctr sig_ok cs' H.
  destruct (validate_op_origination_ok ctx cs src nc ib fee gas_limit ctr sig_ok cs' H)
    as [_ [_ [_ [_ [_ [_ [_ [_ [_ Hcs']]]]]]]]].
  rewrite Hcs'. reflexivity.
Qed.

(* =========================================================================
   Gas accounting — validate_op → cs' (block_gas only)
   ========================================================================= *)

(** Manager ops consume gas from cs.(block_gas).
    apply_op has no gas field; gas is a conflict_state concern only. *)

Theorem validate_op_transaction_gas : forall ctx cs src dst amount fee gas_limit ctr sig_ok cs',
    validate_op ctx cs (OpTransaction src dst amount fee gas_limit ctr sig_ok) = inr cs' ->
    cs'.(block_gas) = cs.(block_gas) - gas_limit.
Proof.
  intros ctx cs src dst amount fee gas_limit ctr sig_ok cs' H.
  destruct (validate_op_transaction_ok ctx cs src dst amount fee gas_limit ctr sig_ok cs' H)
    as [_ [_ [_ [_ [_ [_ [_ Hcs']]]]]]].
  rewrite Hcs'. reflexivity.
Qed.

Theorem validate_op_delegation_gas : forall ctx cs src nd fee gas_limit ctr sig_ok cs',
    validate_op ctx cs (OpDelegation src nd fee gas_limit ctr sig_ok) = inr cs' ->
    cs'.(block_gas) = cs.(block_gas) - gas_limit.
Proof.
  intros ctx cs src nd fee gas_limit ctr sig_ok cs' H.
  destruct (validate_op_delegation_ok ctx cs src nd fee gas_limit ctr sig_ok cs' H)
    as [_ [_ [_ [_ [_ [_ Hcs']]]]]].
  rewrite Hcs'. reflexivity.
Qed.

Theorem validate_op_origination_gas : forall ctx cs src nc ib fee gas_limit ctr sig_ok cs',
    validate_op ctx cs (OpOrigination src nc ib fee gas_limit ctr sig_ok) = inr cs' ->
    cs'.(block_gas) = cs.(block_gas) - gas_limit.
Proof.
  intros ctx cs src nc ib fee gas_limit ctr sig_ok cs' H.
  destruct (validate_op_origination_ok ctx cs src nc ib fee gas_limit ctr sig_ok cs' H)
    as [_ [_ [_ [_ [_ [_ [_ [_ [_ Hcs']]]]]]]]].
  rewrite Hcs'. reflexivity.
Qed.

(* =========================================================================
   ctx accounting — apply_op → ctx' (attesting_power, vote tallies, balances, counters)
   ========================================================================= *)

(** apply_op is total for non-manager ops (always returns Some). *)

Theorem apply_op_attestation_power : forall ctx slot round power sig_ok ctx',
    apply_op ctx (OpAttestation slot round power sig_ok) = Some ctx' ->
    ctx'.(attesting_power) = ctx.(attesting_power) + power.
Proof.
  intros ctx slot round power sig_ok ctx' H.
  cbn [apply_op] in H. injection H as H. subst. reflexivity.
Qed.

Theorem apply_op_ballot_tally : forall ctx delegate yay nay pass period_ok sig_ok ctx',
    apply_op ctx (OpBallot delegate yay nay pass period_ok sig_ok) = Some ctx' ->
    ctx'.(vote_yay)  = ctx.(vote_yay)  + yay  /\
    ctx'.(vote_nay)  = ctx.(vote_nay)  + nay  /\
    ctx'.(vote_pass) = ctx.(vote_pass) + pass.
Proof.
  intros ctx delegate yay nay pass period_ok sig_ok ctx' H.
  cbn [apply_op] in H. injection H as H. subst.
  repeat split; reflexivity.
Qed.

Theorem apply_op_nonce_tip : forall ctx level tip revealer window_ok hash_ok sig_ok ctx',
    apply_op ctx (OpNonceRevelation level tip revealer window_ok hash_ok sig_ok) = Some ctx' ->
    ctx'.(balances) = update_z ctx.(balances) revealer
                        (lookup_z ctx.(balances) revealer + tip).
Proof.
  intros ctx level tip revealer window_ok hash_ok sig_ok ctx' H.
  cbn [apply_op] in H. injection H as H. subst. reflexivity.
Qed.

Theorem apply_op_activation_credit : forall ctx account amount ctx',
    apply_op ctx (OpActivation account amount) = Some ctx' ->
    ctx'.(balances) = update_z ctx.(balances) account
                        (lookup_z ctx.(balances) account + amount).
Proof.
  intros ctx account amount ctx' H.
  cbn [apply_op] in H. injection H as H. subst. reflexivity.
Qed.

Theorem apply_op_evidence_noop : forall ctx accused accuser slash reward valid ctx',
    apply_op ctx (OpDoubleEvidence accused accuser slash reward valid) = Some ctx' ->
    ctx' = ctx.
Proof.
  intros ctx accused accuser slash reward valid ctx' H.
  cbn [apply_op] in H. injection H as H. subst. reflexivity.
Qed.

(** Delegation: fee deducted, counter incremented.
    Uses apply_op_delegation_ok from ValidationTypes. *)
Theorem apply_op_delegation_fee : forall ctx src nd fee gas_limit ctr sig_ok ctx',
    apply_op ctx (OpDelegation src nd fee gas_limit ctr sig_ok) = Some ctx' ->
    ctx'.(balances) = update_z ctx.(balances) src (lookup_z ctx.(balances) src - fee).
Proof.
  intros ctx src nd fee gas_limit ctr sig_ok ctx' H.
  destruct (apply_op_delegation_ok ctx src nd fee gas_limit ctr sig_ok ctx' H)
    as [_ [_ [_ [_ [Hb _]]]]].
  exact Hb.
Qed.

Theorem apply_op_delegation_counter : forall ctx src nd fee gas_limit ctr sig_ok ctx',
    apply_op ctx (OpDelegation src nd fee gas_limit ctr sig_ok) = Some ctx' ->
    ctx'.(counters) = update_z ctx.(counters) src (lookup_z ctx.(counters) src + 1).
Proof.
  intros ctx src nd fee gas_limit ctr sig_ok ctx' H.
  destruct (apply_op_delegation_ok ctx src nd fee gas_limit ctr sig_ok ctx' H)
    as [_ [_ [_ [_ [_ [Hc _]]]]]].
  exact Hc.
Qed.

(** Transaction: counter incremented.
    Uses apply_op_transaction_ok from ValidationTypes. *)
Theorem apply_op_transaction_counter : forall ctx src dst amount fee gas_limit ctr sig_ok ctx',
    apply_op ctx (OpTransaction src dst amount fee gas_limit ctr sig_ok) = Some ctx' ->
    ctx'.(counters) = update_z ctx.(counters) src (lookup_z ctx.(counters) src + 1).
Proof.
  intros ctx src dst amount fee gas_limit ctr sig_ok ctx' H.
  destruct (apply_op_transaction_ok ctx src dst amount fee gas_limit ctr sig_ok ctx' H)
    as [_ [_ [_ [_ Hc]]]].
  exact Hc.
Qed.

(** Origination: counter incremented.
    No apply_op_origination_ok helper; proved directly by destructing guards. *)
Theorem apply_op_origination_counter : forall ctx src nc ib fee gas_limit ctr sig_ok ctx',
    apply_op ctx (OpOrigination src nc ib fee gas_limit ctr sig_ok) = Some ctx' ->
    ctx'.(counters) = update_z ctx.(counters) src (lookup_z ctx.(counters) src + 1).
Proof.
  intros ctx src nc ib fee gas_limit ctr sig_ok ctx' H.
  cbn [apply_op] in H.
  destruct (in_listb src (allocated ctx)); [|discriminate].
  destruct sig_ok; [|discriminate].
  destruct (Z.eqb (lookup_z (counters ctx) src) ctr); [|discriminate].
  destruct (Z.ltb (lookup_z (balances ctx) src) fee); [discriminate|].
  destruct (in_listb nc (allocated ctx)); [discriminate|].
  injection H as H. subst. reflexivity.
Qed.

(* =========================================================================
   OpNoop semantic properties
   ========================================================================= *)

Theorem validate_op_noop_ok : forall ctx cs,
    validate_op ctx cs OpNoop = inr cs.
Proof. intros ctx cs. reflexivity. Qed.

Theorem apply_op_noop_ok : forall ctx,
    apply_op ctx OpNoop = Some ctx.
Proof. intros ctx. reflexivity. Qed.

(* =========================================================================
   validate_all / apply_all structural properties
   ========================================================================= *)

Theorem validate_all_nil : forall ctx cs,
    validate_all ctx cs [] = inr cs.
Proof. intros ctx cs. reflexivity. Qed.

Theorem apply_all_nil : forall ctx,
    apply_all ctx [] = Some ctx.
Proof. intros ctx. reflexivity. Qed.

Theorem co_valid_nil : forall ctx cs, co_valid ctx cs [].
Proof. intros ctx cs. exists cs. reflexivity. Qed.

Theorem safe_to_apply_nil : forall ctx, safe_to_apply ctx [].
Proof. intros ctx. exists ctx. reflexivity. Qed.

(** If [validate_all] succeeds on [ops1 ++ ops2] from [(ctx, cs)], then both
    halves validate: ops1 from cs, and ops2 from the intermediate cs1.
    Note: the SAME fixed ctx is used for both halves (validate_all never
    modifies ctx). *)
Theorem validate_all_suffix_ok : forall ctx cs ops1 ops2,
    co_valid ctx cs (ops1 ++ ops2) ->
    exists cs1,
      co_valid ctx cs ops1 /\
      co_valid ctx cs1 ops2.
Proof.
  unfold co_valid.
  intros ctx cs ops1 ops2 [csfin Hv].
  destruct (validate_all_split ctx cs ops1 ops2 csfin Hv) as [cs1 [H1 H2]].
  exists cs1. split.
  - exists cs1. exact H1.
  - exists csfin. exact H2.
Qed.
