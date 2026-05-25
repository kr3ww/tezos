(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** ValidationTypes — Abstract model of validate.ml / apply.ml.

    Architectural separation (mirroring the real protocol):

    [validate_op ctx cs op] reads [ctx] for precondition checks and
    reads/writes [cs] for conflict detection.  It never writes [ctx].
    Return type: [vres conflict_state].

    [apply_op ctx op] reads and writes [ctx].  It never reads [cs].
    Return type: [option context].

    [validate_all ctx cs ops] folds [validate_op]; [ctx] is read-only,
    only [cs] threads.  It never calls [apply_op].

    [apply_all ctx ops] folds [apply_op]; only [ctx] threads.
    It never calls [validate_op].

    Key soundness property (single-op):
      validate_op ctx cs op = inr cs' -> exists ctx', apply_op ctx op = Some ctx'

    Proved in ValidationProofs.validate_apply_step_agree.
*)

From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.

Definition address := Z.

(* =========================================================================
   Association-list helpers
   ========================================================================= *)

Fixpoint lookup_z (m : list (address * Z)) (a : address) : Z :=
  match m with
  | []             => 0
  | (k, v) :: rest => if Z.eqb k a then v else lookup_z rest a
  end.

Definition update_z (m : list (address * Z)) (a : address) (v : Z)
    : list (address * Z) :=
  (a, v) :: filter (fun p => negb (Z.eqb (fst p) a)) m.

Definition in_listb (k : Z) (l : list Z) : bool := existsb (Z.eqb k) l.

Definition slotround_eqb (p q : Z * Z) : bool :=
  Z.eqb (fst p) (fst q) && Z.eqb (snd p) (snd q).

(* =========================================================================
   Operation kinds
   ========================================================================= *)

Inductive op_kind : Type :=
  | OpAttestation   (slot round power : Z) (sig_ok : bool)
  | OpProposals     (delegate power : Z) (period_ok sig_ok : bool)
  | OpBallot        (delegate yay nay pass : Z) (period_ok sig_ok : bool)
  | OpNonceRevelation (level tip revealer : Z) (window_ok hash_ok sig_ok : bool)
  | OpActivation    (account amount : Z)
  | OpDoubleEvidence (accused accuser slash reward : Z) (valid : bool)
  | OpTransaction   (src dst amount fee gas_limit ctr : Z) (sig_ok : bool)
  | OpDelegation    (src new_delegate fee gas_limit ctr : Z) (sig_ok : bool)
  | OpOrigination   (src new_contract init_balance fee gas_limit ctr : Z) (sig_ok : bool)
  | OpNoop.

(* =========================================================================
   State records
   ========================================================================= *)

(** [context] — persistent blockchain state.
    validate reads this; apply reads and writes it. *)
Record context := mk_context {
  balances        : list (address * Z);
  counters        : list (address * Z);
  attesting_power : Z;
  vote_yay        : Z;
  vote_nay        : Z;
  vote_pass       : Z;
  allocated       : list Z;
  delegates       : list (address * Z);
}.

(** [conflict_state] — per-block transient state.
    validate reads and writes this; apply never touches it.
    [block_gas] tracks remaining block gas budget across validated ops. *)
Record conflict_state := mk_cs {
  consensus_seen  : list (Z * Z);
  proposals_seen  : list Z;
  ballots_seen    : list Z;
  nonces_seen     : list Z;
  activation_seen : list Z;
  denounced_seen  : list Z;
  manager_seen      : list Z;
  origination_seen  : list Z;
  block_gas         : Z;
}.

Definition empty_context : context :=
  mk_context [] [] 0 0 0 0 [] [].

Definition empty_cs : conflict_state :=
  mk_cs [] [] [] [] [] [] [] [] 0.

(* =========================================================================
   Validation error type
   ========================================================================= *)

Inductive validate_error : Type :=
  | ConsensusConflict      (slot : Z)
  | ConsensusBadSignature  (slot : Z)
  | ConsensusNoPower       (slot : Z)
  | ProposalsConflict      (delegate : Z)
  | ProposalsWrongPeriod   (delegate : Z)
  | ProposalsNoPower       (delegate : Z)
  | ProposalsBadSignature  (delegate : Z)
  | BallotConflict         (delegate : Z)
  | BallotWrongPeriod      (delegate : Z)
  | BallotBadSignature     (delegate : Z)
  | NonceConflict          (level : Z)
  | NonceWindowClosed      (level : Z)
  | NonceHashMismatch      (level : Z)
  | NonceBadSignature      (level : Z)
  | NonceBadTip            (level : Z)
  | ActivationConflict     (account : Z)
  | ActivationBadAmount    (account : Z)
  | EvidenceConflict       (accused : Z)
  | EvidenceInvalid        (accused : Z)
  | ManagerConflict        (src : Z)
  | ManagerNotAllocated    (src : Z)
  | ManagerBadSignature    (src : Z)
  | ManagerCounterMismatch (src : Z)
  | ManagerBalanceTooLow   (src : Z)
  | ManagerBadAmount       (src : Z)
  | ManagerGasExceeded     (src : Z)
  | OriginationConflict    (new_contract : Z).

Definition vres A := sum validate_error A.

(* =========================================================================
   validate_op — reads ctx (immutably), reads/writes cs
   ========================================================================= *)

Definition validate_op (ctx : context) (cs : conflict_state)
    (op : op_kind) : vres conflict_state :=
  match op with

  | OpAttestation slot round power sig_ok =>
      if existsb (slotround_eqb (slot, round)) cs.(consensus_seen)
      then inl (ConsensusConflict slot)
      else if negb sig_ok
      then inl (ConsensusBadSignature slot)
      else if Z.leb power 0
      then inl (ConsensusNoPower slot)
      else inr (mk_cs
                  ((slot, round) :: cs.(consensus_seen))
                  cs.(proposals_seen) cs.(ballots_seen)
                  cs.(nonces_seen) cs.(activation_seen)
                  cs.(denounced_seen) cs.(manager_seen)
                  cs.(origination_seen)
                  cs.(block_gas))

  | OpProposals delegate power period_ok sig_ok =>
      if in_listb delegate cs.(proposals_seen)
      then inl (ProposalsConflict delegate)
      else if negb period_ok
      then inl (ProposalsWrongPeriod delegate)
      else if Z.leb power 0
      then inl (ProposalsNoPower delegate)
      else if negb sig_ok
      then inl (ProposalsBadSignature delegate)
      else inr (mk_cs
                  cs.(consensus_seen)
                  (delegate :: cs.(proposals_seen))
                  cs.(ballots_seen)
                  cs.(nonces_seen) cs.(activation_seen)
                  cs.(denounced_seen) cs.(manager_seen)
                  cs.(origination_seen)
                  cs.(block_gas))

  | OpBallot delegate yay nay pass period_ok sig_ok =>
      if in_listb delegate cs.(ballots_seen)
      then inl (BallotConflict delegate)
      else if negb period_ok
      then inl (BallotWrongPeriod delegate)
      else if negb sig_ok
      then inl (BallotBadSignature delegate)
      else inr (mk_cs
                  cs.(consensus_seen)
                  cs.(proposals_seen)
                  (delegate :: cs.(ballots_seen))
                  cs.(nonces_seen) cs.(activation_seen)
                  cs.(denounced_seen) cs.(manager_seen)
                  cs.(origination_seen)
                  cs.(block_gas))

  | OpNonceRevelation level tip revealer window_ok hash_ok sig_ok =>
      if in_listb level cs.(nonces_seen)
      then inl (NonceConflict level)
      else if negb window_ok
      then inl (NonceWindowClosed level)
      else if negb hash_ok
      then inl (NonceHashMismatch level)
      else if negb sig_ok
      then inl (NonceBadSignature level)
      else if Z.ltb tip 0
      then inl (NonceBadTip level)
      else inr (mk_cs
                  cs.(consensus_seen)
                  cs.(proposals_seen) cs.(ballots_seen)
                  (level :: cs.(nonces_seen))
                  cs.(activation_seen)
                  cs.(denounced_seen) cs.(manager_seen)
                  cs.(origination_seen)
                  cs.(block_gas))

  | OpActivation account amount =>
      if in_listb account cs.(activation_seen)
      then inl (ActivationConflict account)
      else if Z.ltb amount 0
      then inl (ActivationBadAmount account)
      else inr (mk_cs
                  cs.(consensus_seen)
                  cs.(proposals_seen) cs.(ballots_seen)
                  cs.(nonces_seen)
                  (account :: cs.(activation_seen))
                  cs.(denounced_seen) cs.(manager_seen)
                  cs.(origination_seen)
                  cs.(block_gas))

  | OpDoubleEvidence accused accuser slash reward valid =>
      if in_listb accused cs.(denounced_seen)
      then inl (EvidenceConflict accused)
      else if negb valid
      then inl (EvidenceInvalid accused)
      else inr (mk_cs
                  cs.(consensus_seen)
                  cs.(proposals_seen) cs.(ballots_seen)
                  cs.(nonces_seen) cs.(activation_seen)
                  (accused :: cs.(denounced_seen))
                  cs.(manager_seen)
                  cs.(origination_seen)
                  cs.(block_gas))

  | OpTransaction src dst amount fee gas_limit ctr sig_ok =>
      if in_listb src cs.(manager_seen)
      then inl (ManagerConflict src)
      else if negb (in_listb src ctx.(allocated))
      then inl (ManagerNotAllocated src)
      else if negb sig_ok
      then inl (ManagerBadSignature src)
      else if negb (Z.eqb (lookup_z ctx.(counters) src) ctr)
      then inl (ManagerCounterMismatch src)
      else if Z.ltb (lookup_z ctx.(balances) src) fee
      then inl (ManagerBalanceTooLow src)
      else if Z.ltb amount 0
      then inl (ManagerBadAmount src)
      else if Z.ltb cs.(block_gas) gas_limit
      then inl (ManagerGasExceeded src)
      else inr (mk_cs
                  cs.(consensus_seen)
                  cs.(proposals_seen) cs.(ballots_seen)
                  cs.(nonces_seen) cs.(activation_seen)
                  cs.(denounced_seen)
                  (src :: cs.(manager_seen))
                  cs.(origination_seen)
                  (cs.(block_gas) - gas_limit))

  | OpDelegation src new_delegate fee gas_limit ctr sig_ok =>
      if in_listb src cs.(manager_seen)
      then inl (ManagerConflict src)
      else if negb (in_listb src ctx.(allocated))
      then inl (ManagerNotAllocated src)
      else if negb sig_ok
      then inl (ManagerBadSignature src)
      else if negb (Z.eqb (lookup_z ctx.(counters) src) ctr)
      then inl (ManagerCounterMismatch src)
      else if Z.ltb (lookup_z ctx.(balances) src) fee
      then inl (ManagerBalanceTooLow src)
      else if Z.ltb cs.(block_gas) gas_limit
      then inl (ManagerGasExceeded src)
      else inr (mk_cs
                  cs.(consensus_seen)
                  cs.(proposals_seen) cs.(ballots_seen)
                  cs.(nonces_seen) cs.(activation_seen)
                  cs.(denounced_seen)
                  (src :: cs.(manager_seen))
                  cs.(origination_seen)
                  (cs.(block_gas) - gas_limit))

  | OpOrigination src new_contract init_balance fee gas_limit ctr sig_ok =>
      if in_listb src cs.(manager_seen)
      then inl (ManagerConflict src)
      else if negb (in_listb src ctx.(allocated))
      then inl (ManagerNotAllocated src)
      else if negb sig_ok
      then inl (ManagerBadSignature src)
      else if negb (Z.eqb (lookup_z ctx.(counters) src) ctr)
      then inl (ManagerCounterMismatch src)
      else if Z.ltb (lookup_z ctx.(balances) src) fee
      then inl (ManagerBalanceTooLow src)
      else if Z.ltb cs.(block_gas) gas_limit
      then inl (ManagerGasExceeded src)
      else if in_listb new_contract cs.(origination_seen)
      then inl (OriginationConflict new_contract)
      else if in_listb new_contract cs.(activation_seen)
      then inl (OriginationConflict new_contract)
      else if in_listb new_contract ctx.(allocated)
      then inl (OriginationConflict new_contract)
      else inr (mk_cs
                  cs.(consensus_seen)
                  cs.(proposals_seen) cs.(ballots_seen)
                  cs.(nonces_seen) cs.(activation_seen)
                  cs.(denounced_seen)
                  (src :: cs.(manager_seen))
                  (new_contract :: cs.(origination_seen))
                  (cs.(block_gas) - gas_limit))

  | OpNoop => inr cs
  end.

(* =========================================================================
   apply_op — reads/writes ctx, never touches cs
   ========================================================================= *)

(** [apply_op ctx op] applies [op] to [ctx].
    No conflict-state argument: apply trusts that validate already checked conflicts.
    No gas check: gas was checked by validate_op via cs.block_gas.
    For consensus/voting/anonymous ops: always returns [Some] (no ctx preconditions).
    For manager ops: re-checks ctx preconditions (balance, counter, allocation)
    so that the single-op soundness theorem is non-trivial. *)

Definition apply_op (ctx : context) (op : op_kind) : option context :=
  match op with

  | OpAttestation slot round power sig_ok =>
      Some (mk_context
              ctx.(balances) ctx.(counters)
              (ctx.(attesting_power) + power)
              ctx.(vote_yay) ctx.(vote_nay) ctx.(vote_pass)
              ctx.(allocated) ctx.(delegates))

  | OpProposals delegate power period_ok sig_ok =>
      (* proposals recorded in cs; no ctx state change *)
      Some ctx

  | OpBallot delegate yay nay pass period_ok sig_ok =>
      Some (mk_context
              ctx.(balances) ctx.(counters)
              ctx.(attesting_power)
              (ctx.(vote_yay)  + yay)
              (ctx.(vote_nay)  + nay)
              (ctx.(vote_pass) + pass)
              ctx.(allocated) ctx.(delegates))

  | OpNonceRevelation level tip revealer window_ok hash_ok sig_ok =>
      Some (mk_context
              (update_z ctx.(balances) revealer
                 (lookup_z ctx.(balances) revealer + tip))
              ctx.(counters)
              ctx.(attesting_power)
              ctx.(vote_yay) ctx.(vote_nay) ctx.(vote_pass)
              ctx.(allocated) ctx.(delegates))

  | OpActivation account amount =>
      Some (mk_context
              (update_z ctx.(balances) account
                 (lookup_z ctx.(balances) account + amount))
              ctx.(counters)
              ctx.(attesting_power)
              ctx.(vote_yay) ctx.(vote_nay) ctx.(vote_pass)
              (account :: ctx.(allocated))
              ctx.(delegates))

  | OpDoubleEvidence accused accuser slash reward valid =>
      (* Slashing is deferred to end-of-block finalization (apply_denunciations).
         Per-operation apply records the denunciation but does not modify ctx. *)
      Some ctx

  | OpTransaction src dst amount fee gas_limit ctr sig_ok =>
      if negb (in_listb src ctx.(allocated)) then None
      else if negb sig_ok then None
      else if negb (Z.eqb (lookup_z ctx.(counters) src) ctr) then None
      else if Z.ltb (lookup_z ctx.(balances) src) fee then None
      else
        let bal_after_fee := lookup_z ctx.(balances) src - fee in
        let bal_src' :=
          if Z.leb amount bal_after_fee then bal_after_fee - amount
          else bal_after_fee in
        let bal_dst' :=
          if Z.leb amount bal_after_fee then lookup_z ctx.(balances) dst + amount
          else lookup_z ctx.(balances) dst in
        let new_bal := update_z (update_z ctx.(balances) src bal_src') dst bal_dst' in
        let new_ctr := update_z ctx.(counters) src (lookup_z ctx.(counters) src + 1) in
        Some (mk_context
                new_bal new_ctr
                ctx.(attesting_power)
                ctx.(vote_yay) ctx.(vote_nay) ctx.(vote_pass)
                ctx.(allocated) ctx.(delegates))

  | OpDelegation src new_delegate fee gas_limit ctr sig_ok =>
      if negb (in_listb src ctx.(allocated)) then None
      else if negb sig_ok then None
      else if negb (Z.eqb (lookup_z ctx.(counters) src) ctr) then None
      else if Z.ltb (lookup_z ctx.(balances) src) fee then None
      else
        let new_bal :=
          update_z ctx.(balances) src (lookup_z ctx.(balances) src - fee) in
        let new_ctr :=
          update_z ctx.(counters) src (lookup_z ctx.(counters) src + 1) in
        let new_del :=
          update_z ctx.(delegates) src new_delegate in
        Some (mk_context
                new_bal new_ctr
                ctx.(attesting_power)
                ctx.(vote_yay) ctx.(vote_nay) ctx.(vote_pass)
                ctx.(allocated) new_del)

  | OpOrigination src new_contract init_balance fee gas_limit ctr sig_ok =>
      if negb (in_listb src ctx.(allocated)) then None
      else if negb sig_ok then None
      else if negb (Z.eqb (lookup_z ctx.(counters) src) ctr) then None
      else if Z.ltb (lookup_z ctx.(balances) src) fee then None
      else if in_listb new_contract ctx.(allocated) then None
      else
        let bal_after_fee := lookup_z ctx.(balances) src - fee in
        let bal_src' :=
          if Z.leb init_balance bal_after_fee then bal_after_fee - init_balance
          else bal_after_fee in
        let new_alloc :=
          if Z.leb init_balance bal_after_fee then new_contract :: ctx.(allocated)
          else ctx.(allocated) in
        let bal_new_c' :=
          if Z.leb init_balance bal_after_fee then init_balance else 0 in
        let new_bal :=
          update_z (update_z ctx.(balances) src bal_src') new_contract bal_new_c' in
        let new_ctr :=
          update_z ctx.(counters) src (lookup_z ctx.(counters) src + 1) in
        Some (mk_context
                new_bal new_ctr
                ctx.(attesting_power)
                ctx.(vote_yay) ctx.(vote_nay) ctx.(vote_pass)
                new_alloc ctx.(delegates))

  | OpNoop => Some ctx
  end.

(* =========================================================================
   List folds
   ========================================================================= *)

(** validate_all: ctx is read-only; only cs threads.  Never calls apply_op. *)
Fixpoint validate_all (ctx : context) (cs : conflict_state)
    (ops : list op_kind) : vres conflict_state :=
  match ops with
  | []         => inr cs
  | op :: rest =>
      match validate_op ctx cs op with
      | inl err => inl err
      | inr cs' => validate_all ctx cs' rest
      end
  end.

(** apply_all: only ctx threads.  Never calls validate_op. *)
Fixpoint apply_all (ctx : context) (ops : list op_kind) : option context :=
  match ops with
  | []         => Some ctx
  | op :: rest =>
      match apply_op ctx op with
      | None      => None
      | Some ctx' => apply_all ctx' rest
      end
  end.

(* =========================================================================
   Top-level predicates
   ========================================================================= *)

Definition co_valid (ctx : context) (cs : conflict_state)
    (ops : list op_kind) : Prop :=
  exists cs', validate_all ctx cs ops = inr cs'.

Definition safe_to_apply (ctx : context) (ops : list op_kind) : Prop :=
  exists ctx', apply_all ctx ops = Some ctx'.

(* =========================================================================
   Membership helper lemmas
   ========================================================================= *)

Lemma in_listb_true : forall (l : list Z) k,
    in_listb k l = true <-> In k l.
Proof.
  intros l k. unfold in_listb. rewrite existsb_exists. split.
  - intros [x [Hin Heq]]. apply Z.eqb_eq in Heq. subst. exact Hin.
  - intros Hin. exists k. split; [exact Hin | apply Z.eqb_refl].
Qed.

Lemma in_listb_false : forall (l : list Z) k,
    in_listb k l = false <-> ~ In k l.
Proof.
  intros l k. split.
  - intros H Hin. apply in_listb_true in Hin. rewrite H in Hin. discriminate.
  - intros Hni. destruct (in_listb k l) eqn:E.
    + apply in_listb_true in E. exfalso. exact (Hni E).
    + reflexivity.
Qed.

Lemma existsb_zeqb_true : forall (l : list Z) k,
    existsb (Z.eqb k) l = true <-> In k l.
Proof. exact in_listb_true. Qed.

Lemma existsb_zeqb_false : forall (l : list Z) k,
    existsb (Z.eqb k) l = false <-> ~ In k l.
Proof. exact in_listb_false. Qed.

Lemma slotround_eqb_iff : forall (l : list (Z * Z)) s r,
    existsb (slotround_eqb (s, r)) l = true <-> In (s, r) l.
Proof.
  intros l s r. unfold slotround_eqb. rewrite existsb_exists. split.
  - intros [[s' r'] [Hin Heq]]. simpl in Heq.
    apply andb_prop in Heq. destruct Heq as [Hs Hr].
    apply Z.eqb_eq in Hs. apply Z.eqb_eq in Hr. subst. exact Hin.
  - intros Hin. exists (s, r). split; [exact Hin|].
    simpl. rewrite Z.eqb_refl. rewrite Z.eqb_refl. reflexivity.
Qed.

Lemma slotround_eqb_false_iff : forall (l : list (Z * Z)) s r,
    existsb (slotround_eqb (s, r)) l = false <-> ~ In (s, r) l.
Proof.
  intros l s r. split.
  - intros H Hin. apply slotround_eqb_iff in Hin. rewrite H in Hin. discriminate.
  - intros Hni. destruct (existsb (slotround_eqb (s, r)) l) eqn:E.
    + apply slotround_eqb_iff in E. exfalso. exact (Hni E).
    + reflexivity.
Qed.

(* =========================================================================
   validate_op success lemmas — facts about returned cs'
   ========================================================================= *)

Lemma validate_op_attestation_ok : forall ctx cs slot round power sig_ok cs',
    validate_op ctx cs (OpAttestation slot round power sig_ok) = inr cs' ->
    ~ In (slot, round) cs.(consensus_seen)
    /\ sig_ok = true
    /\ 0 < power
    /\ cs' = mk_cs ((slot, round) :: cs.(consensus_seen))
                   cs.(proposals_seen) cs.(ballots_seen)
                   cs.(nonces_seen) cs.(activation_seen)
                   cs.(denounced_seen) cs.(manager_seen)
                   cs.(origination_seen)
                   cs.(block_gas).
Proof.
  intros ctx cs slot round power sig_ok cs' H.
  cbn [validate_op] in H.
  destruct (existsb (slotround_eqb (slot, round)) (consensus_seen cs)) eqn:He;
    [discriminate|].
  destruct sig_ok eqn:Hs; [|discriminate].
  destruct (Z.leb power 0) eqn:Hp; [discriminate|].
  injection H as H. subst.
  apply slotround_eqb_false_iff in He.
  apply Z.leb_gt in Hp.
  repeat split; try assumption; reflexivity.
Qed.

Lemma validate_op_proposals_ok : forall ctx cs delegate power period_ok sig_ok cs',
    validate_op ctx cs (OpProposals delegate power period_ok sig_ok) = inr cs' ->
    ~ In delegate cs.(proposals_seen)
    /\ period_ok = true
    /\ 0 < power
    /\ sig_ok = true
    /\ cs' = mk_cs cs.(consensus_seen)
                   (delegate :: cs.(proposals_seen))
                   cs.(ballots_seen)
                   cs.(nonces_seen) cs.(activation_seen)
                   cs.(denounced_seen) cs.(manager_seen)
                   cs.(origination_seen)
                   cs.(block_gas).
Proof.
  intros ctx cs delegate power period_ok sig_ok cs' H.
  cbn [validate_op] in H.
  destruct (in_listb delegate (proposals_seen cs)) eqn:He; [discriminate|].
  destruct period_ok eqn:Hp; [|discriminate].
  destruct (Z.leb power 0) eqn:Hpow; [discriminate|].
  destruct sig_ok eqn:Hs; [|discriminate].
  injection H as H. subst.
  apply in_listb_false in He.
  apply Z.leb_gt in Hpow.
  repeat split; try assumption; reflexivity.
Qed.

Lemma validate_op_ballot_ok : forall ctx cs delegate yay nay pass period_ok sig_ok cs',
    validate_op ctx cs (OpBallot delegate yay nay pass period_ok sig_ok) = inr cs' ->
    ~ In delegate cs.(ballots_seen)
    /\ period_ok = true
    /\ sig_ok = true
    /\ cs' = mk_cs cs.(consensus_seen) cs.(proposals_seen)
                   (delegate :: cs.(ballots_seen))
                   cs.(nonces_seen) cs.(activation_seen)
                   cs.(denounced_seen) cs.(manager_seen)
                   cs.(origination_seen)
                   cs.(block_gas).
Proof.
  intros ctx cs delegate yay nay pass period_ok sig_ok cs' H.
  cbn [validate_op] in H.
  destruct (in_listb delegate (ballots_seen cs)) eqn:He; [discriminate|].
  destruct period_ok eqn:Hp; [|discriminate].
  destruct sig_ok eqn:Hs; [|discriminate].
  injection H as H. subst.
  apply in_listb_false in He.
  repeat split; try assumption; reflexivity.
Qed.

Lemma validate_op_nonce_ok : forall ctx cs level tip revealer w h s cs',
    validate_op ctx cs (OpNonceRevelation level tip revealer w h s) = inr cs' ->
    ~ In level cs.(nonces_seen)
    /\ w = true /\ h = true /\ s = true
    /\ 0 <= tip
    /\ cs' = mk_cs cs.(consensus_seen) cs.(proposals_seen) cs.(ballots_seen)
                   (level :: cs.(nonces_seen))
                   cs.(activation_seen)
                   cs.(denounced_seen) cs.(manager_seen)
                   cs.(origination_seen)
                   cs.(block_gas).
Proof.
  intros ctx cs level tip revealer w h s cs' H.
  cbn [validate_op] in H.
  destruct (in_listb level (nonces_seen cs)) eqn:He; [discriminate|].
  destruct w eqn:Hw; [|discriminate].
  destruct h eqn:Hh; [|discriminate].
  destruct s eqn:Hs; [|discriminate].
  destruct (Z.ltb tip 0) eqn:Ht; [discriminate|].
  injection H as H. subst.
  apply in_listb_false in He. apply Z.ltb_ge in Ht.
  repeat split; try assumption; reflexivity.
Qed.

Lemma validate_op_activation_ok : forall ctx cs account amount cs',
    validate_op ctx cs (OpActivation account amount) = inr cs' ->
    ~ In account cs.(activation_seen)
    /\ 0 <= amount
    /\ cs' = mk_cs cs.(consensus_seen) cs.(proposals_seen) cs.(ballots_seen)
                   cs.(nonces_seen)
                   (account :: cs.(activation_seen))
                   cs.(denounced_seen) cs.(manager_seen)
                   cs.(origination_seen)
                   cs.(block_gas).
Proof.
  intros ctx cs account amount cs' H.
  cbn [validate_op] in H.
  destruct (in_listb account (activation_seen cs)) eqn:He; [discriminate|].
  destruct (Z.ltb amount 0) eqn:Ha; [discriminate|].
  injection H as H. subst.
  apply in_listb_false in He. apply Z.ltb_ge in Ha.
  repeat split; try assumption; reflexivity.
Qed.

Lemma validate_op_evidence_ok : forall ctx cs accused accuser slash reward valid cs',
    validate_op ctx cs (OpDoubleEvidence accused accuser slash reward valid) = inr cs' ->
    ~ In accused cs.(denounced_seen)
    /\ valid = true
    /\ cs' = mk_cs cs.(consensus_seen) cs.(proposals_seen) cs.(ballots_seen)
                   cs.(nonces_seen) cs.(activation_seen)
                   (accused :: cs.(denounced_seen))
                   cs.(manager_seen)
                   cs.(origination_seen)
                   cs.(block_gas).
Proof.
  intros ctx cs accused accuser slash reward valid cs' H.
  cbn [validate_op] in H.
  destruct (in_listb accused (denounced_seen cs)) eqn:He; [discriminate|].
  destruct valid eqn:Hv; [|discriminate].
  injection H as H. subst.
  apply in_listb_false in He.
  repeat split; try assumption; reflexivity.
Qed.

Lemma validate_op_transaction_ok : forall ctx cs src dst amount fee gas_limit ctr sig_ok cs',
    validate_op ctx cs (OpTransaction src dst amount fee gas_limit ctr sig_ok) = inr cs' ->
    ~ In src cs.(manager_seen)
    /\ In src ctx.(allocated)
    /\ sig_ok = true
    /\ lookup_z ctx.(counters) src = ctr
    /\ fee <= lookup_z ctx.(balances) src
    /\ 0 <= amount
    /\ gas_limit <= cs.(block_gas)
    /\ cs' = mk_cs cs.(consensus_seen) cs.(proposals_seen) cs.(ballots_seen)
                   cs.(nonces_seen) cs.(activation_seen) cs.(denounced_seen)
                   (src :: cs.(manager_seen))
                   cs.(origination_seen)
                   (cs.(block_gas) - gas_limit).
Proof.
  intros ctx cs src dst amount fee gas_limit ctr sig_ok cs' H.
  cbn [validate_op] in H.
  destruct (in_listb src (manager_seen cs)) eqn:Hm; [discriminate|].
  destruct (in_listb src (allocated ctx)) eqn:Ha; [|discriminate].
  destruct sig_ok eqn:Hs; [|discriminate].
  destruct (Z.eqb (lookup_z (counters ctx) src) ctr) eqn:Hc; [|discriminate].
  destruct (Z.ltb (lookup_z (balances ctx) src) fee) eqn:Hb; [discriminate|].
  destruct (Z.ltb amount 0) eqn:Hamount; [discriminate|].
  destruct (Z.ltb (block_gas cs) gas_limit) eqn:Hg; [discriminate|].
  injection H as H. subst.
  apply in_listb_false in Hm. apply in_listb_true in Ha.
  apply Z.eqb_eq in Hc. apply Z.ltb_ge in Hb. apply Z.ltb_ge in Hamount. apply Z.ltb_ge in Hg.
  repeat split; try assumption; reflexivity.
Qed.

Lemma validate_op_delegation_ok : forall ctx cs src nd fee gas_limit ctr sig_ok cs',
    validate_op ctx cs (OpDelegation src nd fee gas_limit ctr sig_ok) = inr cs' ->
    ~ In src cs.(manager_seen)
    /\ In src ctx.(allocated)
    /\ sig_ok = true
    /\ lookup_z ctx.(counters) src = ctr
    /\ fee <= lookup_z ctx.(balances) src
    /\ gas_limit <= cs.(block_gas)
    /\ cs' = mk_cs cs.(consensus_seen) cs.(proposals_seen) cs.(ballots_seen)
                   cs.(nonces_seen) cs.(activation_seen) cs.(denounced_seen)
                   (src :: cs.(manager_seen))
                   cs.(origination_seen)
                   (cs.(block_gas) - gas_limit).
Proof.
  intros ctx cs src nd fee gas_limit ctr sig_ok cs' H.
  cbn [validate_op] in H.
  destruct (in_listb src (manager_seen cs)) eqn:Hm; [discriminate|].
  destruct (in_listb src (allocated ctx)) eqn:Ha; [|discriminate].
  destruct sig_ok eqn:Hs; [|discriminate].
  destruct (Z.eqb (lookup_z (counters ctx) src) ctr) eqn:Hc; [|discriminate].
  destruct (Z.ltb (lookup_z (balances ctx) src) fee) eqn:Hb; [discriminate|].
  destruct (Z.ltb (block_gas cs) gas_limit) eqn:Hg; [discriminate|].
  injection H as H. subst.
  apply in_listb_false in Hm. apply in_listb_true in Ha.
  apply Z.eqb_eq in Hc. apply Z.ltb_ge in Hb. apply Z.ltb_ge in Hg.
  repeat split; try assumption; reflexivity.
Qed.

Lemma validate_op_origination_ok : forall ctx cs src nc ib fee gas_limit ctr sig_ok cs',
    validate_op ctx cs (OpOrigination src nc ib fee gas_limit ctr sig_ok) = inr cs' ->
    ~ In src cs.(manager_seen)
    /\ In src ctx.(allocated)
    /\ sig_ok = true
    /\ lookup_z ctx.(counters) src = ctr
    /\ fee <= lookup_z ctx.(balances) src
    /\ gas_limit <= cs.(block_gas)
    /\ ~ In nc cs.(origination_seen)
    /\ ~ In nc cs.(activation_seen)
    /\ ~ In nc ctx.(allocated)
    /\ cs' = mk_cs cs.(consensus_seen) cs.(proposals_seen) cs.(ballots_seen)
                   cs.(nonces_seen) cs.(activation_seen) cs.(denounced_seen)
                   (src :: cs.(manager_seen))
                   (nc :: cs.(origination_seen))
                   (cs.(block_gas) - gas_limit).
Proof.
  intros ctx cs src nc ib fee gas_limit ctr sig_ok cs' H.
  cbn [validate_op] in H.
  destruct (in_listb src (manager_seen cs)) eqn:Hm; [discriminate|].
  destruct (in_listb src (allocated ctx)) eqn:Ha; [|discriminate].
  destruct sig_ok eqn:Hs; [|discriminate].
  destruct (Z.eqb (lookup_z (counters ctx) src) ctr) eqn:Hc; [|discriminate].
  destruct (Z.ltb (lookup_z (balances ctx) src) fee) eqn:Hb; [discriminate|].
  destruct (Z.ltb (block_gas cs) gas_limit) eqn:Hg; [discriminate|].
  destruct (in_listb nc (origination_seen cs)) eqn:Ho; [discriminate|].
  destruct (in_listb nc (activation_seen cs)) eqn:Hact; [discriminate|].
  destruct (in_listb nc (allocated ctx)) eqn:Hnc; [discriminate|].
  injection H as H. subst.
  apply in_listb_false in Hm. apply in_listb_true in Ha.
  apply Z.eqb_eq in Hc. apply Z.ltb_ge in Hb. apply Z.ltb_ge in Hg.
  apply in_listb_false in Ho. apply in_listb_false in Hact.
  apply in_listb_false in Hnc.
  repeat split; try assumption; reflexivity.
Qed.

(* =========================================================================
   apply_op success lemmas — facts about returned ctx'
   ========================================================================= *)

Lemma apply_op_transaction_ok : forall ctx src dst amount fee gas_limit ctr sig_ok ctx',
    apply_op ctx (OpTransaction src dst amount fee gas_limit ctr sig_ok) = Some ctx' ->
    In src ctx.(allocated)
    /\ sig_ok = true
    /\ lookup_z ctx.(counters) src = ctr
    /\ fee <= lookup_z ctx.(balances) src
    /\ ctx'.(counters) = update_z ctx.(counters) src (lookup_z ctx.(counters) src + 1).
Proof.
  intros ctx src dst amount fee gas_limit ctr sig_ok ctx' H.
  cbn [apply_op] in H.
  destruct (in_listb src (allocated ctx)) eqn:Ha; [|discriminate].
  destruct sig_ok eqn:Hs; [|discriminate].
  destruct (Z.eqb (lookup_z (counters ctx) src) ctr) eqn:Hc; [|discriminate].
  destruct (Z.ltb (lookup_z (balances ctx) src) fee) eqn:Hb; [discriminate|].
  injection H as H. subst.
  apply in_listb_true in Ha. apply Z.eqb_eq in Hc. apply Z.ltb_ge in Hb.
  (* Use individual splits to avoid goal-count sensitivity *)
  split; [exact Ha|].
  split; [reflexivity|].   (* sig_ok = true: sig_ok was subst'd to true *)
  split; [exact Hc|].
  split; [exact Hb|].
  reflexivity.
Qed.

Lemma apply_op_delegation_ok : forall ctx src nd fee gas_limit ctr sig_ok ctx',
    apply_op ctx (OpDelegation src nd fee gas_limit ctr sig_ok) = Some ctx' ->
    In src ctx.(allocated)
    /\ sig_ok = true
    /\ lookup_z ctx.(counters) src = ctr
    /\ fee <= lookup_z ctx.(balances) src
    /\ ctx'.(balances) = update_z ctx.(balances) src (lookup_z ctx.(balances) src - fee)
    /\ ctx'.(counters) = update_z ctx.(counters) src (lookup_z ctx.(counters) src + 1)
    /\ ctx'.(delegates) = update_z ctx.(delegates) src nd.
Proof.
  intros ctx src nd fee gas_limit ctr sig_ok ctx' H.
  cbn [apply_op] in H.
  destruct (in_listb src (allocated ctx)) eqn:Ha; [|discriminate].
  destruct sig_ok eqn:Hs; [|discriminate].
  destruct (Z.eqb (lookup_z (counters ctx) src) ctr) eqn:Hc; [|discriminate].
  destruct (Z.ltb (lookup_z (balances ctx) src) fee) eqn:Hb; [discriminate|].
  injection H as H. subst.
  apply in_listb_true in Ha. apply Z.eqb_eq in Hc. apply Z.ltb_ge in Hb.
  split; [exact Ha|].
  split; [reflexivity|].   (* sig_ok = true: sig_ok was subst'd to true *)
  split; [exact Hc|].
  split; [exact Hb|].
  split; [reflexivity|].
  split; [reflexivity|].
  reflexivity.
Qed.
