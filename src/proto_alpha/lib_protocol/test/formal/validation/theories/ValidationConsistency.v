(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>     *)
(*                                                                           *)
(*****************************************************************************)

(** ValidationConsistency — Ground witnesses and axiom audit.

    Proves:
    1. [spec_is_inhabited]: the empty list witnesses [co_valid], ruling out
       vacuous theorems.
    2. Ground-term examples: specific operation sequences with known outcomes,
       verified by [reflexivity] (kernel computation, no proof search).
       Covers all 9 op kinds: Attestation, Proposals, Ballot, NonceRevelation,
       Activation, DoubleEvidence, Transaction, Delegation, Origination.

       Each op kind has:
         validate_op ctx cs op — examples showing the returned cs'
         apply_op    ctx op    — examples showing the returned ctx'

    3. [Print Assumptions] on key theorems — must return
       "Closed under the global context" (zero axioms, except soundness which
       is Admitted).

    The [mk_cs] field order is:
      consensus_seen proposals_seen ballots_seen nonces_seen activation_seen
      denounced_seen manager_seen origination_seen block_gas.

    The [mk_context] field order is:
      balances counters attesting_power vote_yay vote_nay vote_pass
      allocated delegates.
*)

From ValidationSpec Require Import ValidationTypes ValidationProofs ValidationSemantics.
From Stdlib Require Import ZArith List Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   1. Inhabited witness
   ========================================================================= *)

Theorem spec_is_inhabited : forall ctx cs, co_valid ctx cs [].
Proof. exact co_valid_nil. Qed.

(* =========================================================================
   Test contexts and conflict states
   ========================================================================= *)

(** [ctx_mgr]: account 1 funded (balance=100, counter=0) and allocated.
    Suitable for manager op tests. *)
Definition ctx_mgr : context :=
  mk_context [(1, 100)] [(1, 0)] 0 0 0 0 [1] [].

(** [cs_mgr]: fresh conflict state with block_gas=1000. *)
Definition cs_mgr : conflict_state :=
  mk_cs [] [] [] [] [] [] [] [] 1000.

(** [ctx_two]: two funded accounts — 1 (balance=100) and 2 (balance=50). *)
Definition ctx_two : context :=
  mk_context [(1, 100); (2, 50)] [(1, 0); (2, 0)] 0 0 0 0 [1; 2] [].

(** [cs_two]: fresh conflict state with block_gas=2000. *)
Definition cs_two : conflict_state :=
  mk_cs [] [] [] [] [] [] [] [] 2000.

(* =========================================================================
   2a. Consensus (OpAttestation)
   ========================================================================= *)

(** Duplicate (slot, round) pair → ConsensusConflict. *)
Example ex_duplicate_attestation :
    validate_all empty_context empty_cs
      [OpAttestation 5 2 10 true; OpAttestation 5 2 8 true] =
    inl (ConsensusConflict 5).
Proof. reflexivity. Qed.

(** Bad signature → ConsensusBadSignature. *)
Example ex_attestation_bad_sig :
    validate_op empty_context empty_cs (OpAttestation 5 2 10 false) =
    inl (ConsensusBadSignature 5).
Proof. reflexivity. Qed.

(** Zero power → ConsensusNoPower. *)
Example ex_attestation_no_power :
    validate_op empty_context empty_cs (OpAttestation 5 2 0 true) =
    inl (ConsensusNoPower 5).
Proof. reflexivity. Qed.

(** Successful attestation: cs' has (5,2) in consensus_seen. *)
Example ex_attestation_cs :
    validate_op empty_context empty_cs (OpAttestation 5 2 10 true) =
    inr (mk_cs [(5, 2)] [] [] [] [] [] [] [] 0).
Proof. reflexivity. Qed.

(** apply_op: attesting_power += 10. *)
Example ex_attestation_ctx :
    apply_op empty_context (OpAttestation 5 2 10 true) =
    Some (mk_context [] [] 10 0 0 0 [] []).
Proof. reflexivity. Qed.

(* =========================================================================
   2b. Voting (OpProposals)
   ========================================================================= *)

(** Duplicate delegate → ProposalsConflict. *)
Example ex_duplicate_proposals :
    validate_all empty_context empty_cs
      [OpProposals 3 5 true true; OpProposals 3 2 true true] =
    inl (ProposalsConflict 3).
Proof. reflexivity. Qed.

(** Wrong period → ProposalsWrongPeriod. *)
Example ex_proposals_wrong_period :
    validate_op empty_context empty_cs (OpProposals 5 10 false true) =
    inl (ProposalsWrongPeriod 5).
Proof. reflexivity. Qed.

(** Zero power → ProposalsNoPower. *)
Example ex_proposals_no_power :
    validate_op empty_context empty_cs (OpProposals 5 0 true true) =
    inl (ProposalsNoPower 5).
Proof. reflexivity. Qed.

(** Successful proposals: delegate 5 in proposals_seen. *)
Example ex_proposals_cs :
    validate_op empty_context empty_cs (OpProposals 5 10 true true) =
    inr (mk_cs [] [5] [] [] [] [] [] [] 0).
Proof. reflexivity. Qed.

(* =========================================================================
   2c. Voting (OpBallot)
   ========================================================================= *)

(** Duplicate delegate → BallotConflict. *)
Example ex_duplicate_ballot :
    validate_all empty_context empty_cs
      [OpBallot 7 1 0 0 true true; OpBallot 7 0 1 0 true true] =
    inl (BallotConflict 7).
Proof. reflexivity. Qed.

(** Wrong period → BallotWrongPeriod. *)
Example ex_ballot_wrong_period :
    validate_op empty_context empty_cs (OpBallot 7 1 0 0 false true) =
    inl (BallotWrongPeriod 7).
Proof. reflexivity. Qed.

(** Successful ballot: delegate 7 in ballots_seen.
    apply_op: vote_yay += 1. *)
Example ex_ballot_cs :
    validate_op empty_context empty_cs (OpBallot 7 1 0 0 true true) =
    inr (mk_cs [] [] [7] [] [] [] [] [] 0).
Proof. reflexivity. Qed.

Example ex_ballot_ctx :
    apply_op empty_context (OpBallot 7 1 0 0 true true) =
    Some (mk_context [] [] 0 1 0 0 [] []).
Proof. reflexivity. Qed.

(* =========================================================================
   2d. Anonymous (OpNonceRevelation)
   ========================================================================= *)

(** Duplicate level → NonceConflict. *)
Example ex_duplicate_nonce :
    validate_all empty_context empty_cs
      [OpNonceRevelation 10 25 3 true true true;
       OpNonceRevelation 10 25 3 true true true] =
    inl (NonceConflict 10).
Proof. reflexivity. Qed.

(** Window closed → NonceWindowClosed. *)
Example ex_nonce_window_closed :
    validate_op empty_context empty_cs (OpNonceRevelation 10 25 3 false true true) =
    inl (NonceWindowClosed 10).
Proof. reflexivity. Qed.

(** Hash mismatch → NonceHashMismatch. *)
Example ex_nonce_hash_mismatch :
    validate_op empty_context empty_cs (OpNonceRevelation 10 25 3 true false true) =
    inl (NonceHashMismatch 10).
Proof. reflexivity. Qed.

(** Successful nonce: level 10 in nonces_seen.
    apply_op: tip=25 credited to revealer=3. *)
Example ex_nonce_cs :
    validate_op empty_context empty_cs (OpNonceRevelation 10 25 3 true true true) =
    inr (mk_cs [] [] [] [10] [] [] [] [] 0).
Proof. reflexivity. Qed.

Example ex_nonce_ctx :
    apply_op empty_context (OpNonceRevelation 10 25 3 true true true) =
    Some (mk_context [(3, 25)] [] 0 0 0 0 [] []).
Proof. reflexivity. Qed.

(* =========================================================================
   2e. Anonymous (OpActivation)
   ========================================================================= *)

(** Duplicate account → ActivationConflict. *)
Example ex_duplicate_activation :
    validate_all empty_context empty_cs
      [OpActivation 7 500; OpActivation 7 500] =
    inl (ActivationConflict 7).
Proof. reflexivity. Qed.

(** Successful activation: account 7 in activation_seen.
    apply_op: balance 500 credited, account 7 allocated. *)
Example ex_activation_cs :
    validate_op empty_context empty_cs (OpActivation 7 500) =
    inr (mk_cs [] [] [] [] [7] [] [] [] 0).
Proof. reflexivity. Qed.

Example ex_activation_ctx :
    apply_op empty_context (OpActivation 7 500) =
    Some (mk_context [(7, 500)] [] 0 0 0 0 [7] []).
Proof. reflexivity. Qed.

(* =========================================================================
   2f. Anonymous (OpDoubleEvidence)
   ========================================================================= *)

(** Duplicate accused → EvidenceConflict. *)
Example ex_duplicate_evidence :
    validate_all empty_context empty_cs
      [OpDoubleEvidence 2 4 80 40 true;
       OpDoubleEvidence 2 4 80 40 true] =
    inl (EvidenceConflict 2).
Proof. reflexivity. Qed.

(** Invalid evidence → EvidenceInvalid. *)
Example ex_evidence_invalid :
    validate_op empty_context empty_cs (OpDoubleEvidence 2 4 80 40 false) =
    inl (EvidenceInvalid 2).
Proof. reflexivity. Qed.

(** Successful evidence: accused 2 in denounced_seen.
    apply_op: accused slashed (Z.max 0 (0-80)=0), accuser=4 rewarded by 40. *)
Example ex_evidence_cs :
    validate_op empty_context empty_cs (OpDoubleEvidence 2 4 80 40 true) =
    inr (mk_cs [] [] [] [] [] [2] [] [] 0).
Proof. reflexivity. Qed.

Example ex_evidence_ctx :
    apply_op empty_context (OpDoubleEvidence 2 4 80 40 true) =
    Some empty_context.
Proof. reflexivity. Qed.

(* =========================================================================
   2g. Manager (OpTransaction)
   ========================================================================= *)

(** Source not allocated → ManagerNotAllocated. *)
Example ex_transaction_not_allocated :
    validate_op empty_context empty_cs (OpTransaction 1 2 50 10 100 0 true) =
    inl (ManagerNotAllocated 1).
Proof. reflexivity. Qed.

(** Counter mismatch: declared ctr=1 but context counter=0 → ManagerCounterMismatch. *)
Example ex_transaction_counter_mismatch :
    validate_op ctx_mgr cs_mgr (OpTransaction 1 2 50 10 100 1 true) =
    inl (ManagerCounterMismatch 1).
Proof. reflexivity. Qed.

(** Balance too low: fee=101 > balance=100 → ManagerBalanceTooLow. *)
Example ex_transaction_balance_low :
    validate_op ctx_mgr cs_mgr (OpTransaction 1 2 50 101 100 0 true) =
    inl (ManagerBalanceTooLow 1).
Proof. reflexivity. Qed.

(** Gas exceeded: gas_limit=1001 > block_gas=1000 → ManagerGasExceeded. *)
Example ex_transaction_gas_exceeded :
    validate_op ctx_mgr cs_mgr (OpTransaction 1 2 50 10 1001 0 true) =
    inl (ManagerGasExceeded 1).
Proof. reflexivity. Qed.

(** 1M conflict: second op from src=1 → ManagerConflict. *)
Example ex_transaction_1M :
    validate_all ctx_mgr cs_mgr
      [OpTransaction 1 2 0 0 0 0 true;
       OpTransaction 1 2 0 0 0 1 true] =
    inl (ManagerConflict 1).
Proof. reflexivity. Qed.

(** Successful transaction: fee=10, gas=100, amount=50.
    validate_op: src=1 in manager_seen, block_gas=900.
    apply_op: bal_after_fee=90, amount=50≤90, so transfer executes.
      new_bal src=1: 90-50=40; new_bal dst=2: 0+50=50; counter[1]=1. *)
Example ex_transaction_cs :
    validate_op ctx_mgr cs_mgr (OpTransaction 1 2 50 10 100 0 true) =
    inr (mk_cs [] [] [] [] [] [] [1] [] 900).
Proof. reflexivity. Qed.

Example ex_transaction_ctx :
    apply_op ctx_mgr (OpTransaction 1 2 50 10 100 0 true) =
    Some (mk_context [(2, 50); (1, 40)] [(1, 1)] 0 0 0 0 [1] []).
Proof. reflexivity. Qed.

(** Backtracked transaction: amount=95 > bal_after_fee=90.
    Fee taken; transfer not executed. src balance = 90, dst unchanged. *)
Example ex_transaction_backtrack_ctx :
    apply_op ctx_mgr (OpTransaction 1 2 95 10 100 0 true) =
    Some (mk_context [(2, 0); (1, 90)] [(1, 1)] 0 0 0 0 [1] []).
Proof. reflexivity. Qed.

(* =========================================================================
   2h. Manager (OpDelegation)
   ========================================================================= *)

(** Successful delegation: fee=10, gas=100, new_delegate=5.
    validate_op: src=1 in manager_seen, block_gas=900.
    apply_op: new_bal=90, counter[1]=1, delegates[1]=5. *)
Example ex_delegation_cs :
    validate_op ctx_mgr cs_mgr (OpDelegation 1 5 10 100 0 true) =
    inr (mk_cs [] [] [] [] [] [] [1] [] 900).
Proof. reflexivity. Qed.

Example ex_delegation_ctx :
    apply_op ctx_mgr (OpDelegation 1 5 10 100 0 true) =
    Some (mk_context [(1, 90)] [(1, 1)] 0 0 0 0 [1] [(1, 5)]).
Proof. reflexivity. Qed.

(* =========================================================================
   2i. Manager (OpOrigination)
   ========================================================================= *)

(** OriginationConflict: new_contract=1 already in allocated. *)
Example ex_origination_conflict :
    validate_op ctx_mgr cs_mgr (OpOrigination 1 1 30 10 100 0 true) =
    inl (OriginationConflict 1).
Proof. reflexivity. Qed.

(** Successful origination: fee=10, gas=100, new_contract=99, init_balance=30.
    validate_op: src=1 in manager_seen, block_gas=900.
    apply_op: bal_after_fee=90≥30, origination executes.
      bal_src'=60, new_contract=99 allocated, bal[99]=30. *)
Example ex_origination_cs :
    validate_op ctx_mgr cs_mgr (OpOrigination 1 99 30 10 100 0 true) =
    inr (mk_cs [] [] [] [] [] [] [1] [99] 900).
Proof. reflexivity. Qed.

Example ex_origination_ctx :
    apply_op ctx_mgr (OpOrigination 1 99 30 10 100 0 true) =
    Some (mk_context [(99, 30); (1, 60)] [(1, 1)] 0 0 0 0 [99; 1] []).
Proof. reflexivity. Qed.

(** Backtracked origination: init_balance=95 > bal_after_fee=90.
    Fee taken; contract not originated. *)
Example ex_origination_backtrack_ctx :
    apply_op ctx_mgr (OpOrigination 1 99 95 10 100 0 true) =
    Some (mk_context [(99, 0); (1, 90)] [(1, 1)] 0 0 0 0 [1] []).
Proof. reflexivity. Qed.

(* =========================================================================
   2j. Mixed operation lists
   ========================================================================= *)

(** Mixed list: attestation, proposals, ballot, nonce, activation, noop.
    validate_all from (empty_context, empty_cs):
    - OpAttestation 1 0 5 true  → consensus_seen=[(1,0)]
    - OpProposals 3 2 true true → proposals_seen=[3]
    - OpBallot 7 0 1 0 true true → ballots_seen=[7]
    - OpNonceRevelation 4 10 9 true true true → nonces_seen=[4]
    - OpActivation 8 100 → activation_seen=[8]
    - OpNoop → no cs change *)
Example ex_mixed_ops_cs :
    validate_all empty_context empty_cs
      [OpAttestation 1 0 5 true;
       OpProposals 3 2 true true;
       OpBallot 7 0 1 0 true true;
       OpNonceRevelation 4 10 9 true true true;
       OpActivation 8 100;
       OpNoop] =
    inr (mk_cs [(1, 0)] [3] [7] [4] [8] [] [] [] 0).
Proof. reflexivity. Qed.

(** Two sequential manager ops: validate_all threads cs with fixed ctx. *)
Example ex_two_managers_cs :
    validate_all ctx_two cs_two
      [OpTransaction 1 2 10 10 100 0 true;
       OpDelegation 2 5 5 50 0 true] =
    inr (mk_cs [] [] [] [] [] [] [2; 1] [] 1850).
Proof. reflexivity. Qed.

(** apply_all for the same two ops: ctx evolves step by step.
    After OpTransaction 1 2 10 10 100 0:
      bal[1]=80, bal[2]=60, ctr[1]=1
    After OpDelegation 2 5 5 50 0:
      bal[2]=55, ctr[2]=1, delegates[2]=5 *)
Example ex_two_managers_ctx :
    apply_all ctx_two
      [OpTransaction 1 2 10 10 100 0 true;
       OpDelegation 2 5 5 50 0 true] =
    Some (mk_context [(2, 55); (1, 80)] [(2, 1); (1, 1)] 0 0 0 0 [1; 2] [(2, 5)]).
Proof. reflexivity. Qed.

(* =========================================================================
   2k. Soundness witness (uses Admitted soundness)
   ========================================================================= *)

(** The mixed list is co_valid → safe_to_apply. *)
Example ex_soundness_witness :
    safe_to_apply empty_context
      [OpAttestation 1 0 5 true;
       OpProposals 3 2 true true;
       OpNoop].
Proof.
  apply (soundness empty_context empty_cs).
  exists (mk_cs [(1, 0)] [3] [] [] [] [] [] [] 0).
  reflexivity.
Qed.

(** Prefix soundness: [OpAttestation 1 0 5 true] is a safe prefix. *)
Example ex_prefix_safe :
    safe_to_apply empty_context [OpAttestation 1 0 5 true].
Proof.
  apply (soundness_prefix empty_context empty_cs
           [OpAttestation 1 0 5 true]
           [OpProposals 3 2 true true]).
  exists (mk_cs [(1, 0)] [3] [] [] [] [] [] [] 0).
  reflexivity.
Qed.

(* =========================================================================
   3. Print Assumptions audit — must be zero axioms for ALL theorems
      (the historical "except soundness" carve-out closed at V19/V20:
      soundness + soundness_prefix are Qed and Closed)
   ========================================================================= *)

Print Assumptions soundness.
Print Assumptions soundness_prefix.
Print Assumptions validate_apply_step_agree.
Print Assumptions validate_op_attestation_conflict_iff.
Print Assumptions validate_op_transaction_conflict_iff.
Print Assumptions apply_op_delegation_fee.
Print Assumptions apply_op_delegation_counter.
Print Assumptions validate_op_delegation_gas.
Print Assumptions validate_op_transaction_gas.
Print Assumptions apply_op_attestation_power.
Print Assumptions apply_op_ballot_tally.
Print Assumptions apply_op_nonce_tip.
Print Assumptions apply_op_activation_credit.
Print Assumptions apply_op_evidence_noop.
Print Assumptions co_valid_nil.
Print Assumptions validate_all_suffix_ok.
