(** ValidationSemantics — Semantic properties of validate_op and apply_op.

    These theorems characterise the observable behaviour for each of the four
    conflict passes (consensus, voting, anonymous, manager) plus OpNoop:
    - when validate_op succeeds or fails, and with what state change;
    - when apply_op succeeds or fails;
    - how validate_all splits across list append.
*)

From ValidationSpec Require Import ValidationTypes ValidationProofs.
From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   validate_op conflict characterisation — one theorem per pass
   ========================================================================= *)

(** validate_op on OpConsensus fails iff [key] already in [consensus_seen]. *)
Theorem validate_op_consensus_conflict_iff : forall cs key,
    validate_op cs (OpConsensus key) = inl (ConsensusConflict key) <->
    In key cs.(consensus_seen).
Proof.
  intros cs key. unfold validate_op.
  destruct (existsb (Z.eqb key) cs.(consensus_seen)) eqn:He.
  - apply existsb_zeqb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply existsb_zeqb_false in He.
    split; [discriminate | intros H; exfalso; exact (He H)].
Qed.

(** validate_op on OpVoting fails iff [key] already in [voting_seen]. *)
Theorem validate_op_voting_conflict_iff : forall cs key,
    validate_op cs (OpVoting key) = inl (VotingConflict key) <->
    In key cs.(voting_seen).
Proof.
  intros cs key. unfold validate_op.
  destruct (existsb (Z.eqb key) cs.(voting_seen)) eqn:He.
  - apply existsb_zeqb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply existsb_zeqb_false in He.
    split; [discriminate | intros H; exfalso; exact (He H)].
Qed.

(** validate_op on OpAnonymous fails iff [key] already in [anonymous_seen]. *)
Theorem validate_op_anonymous_conflict_iff : forall cs key,
    validate_op cs (OpAnonymous key) = inl (AnonymousConflict key) <->
    In key cs.(anonymous_seen).
Proof.
  intros cs key. unfold validate_op.
  destruct (existsb (Z.eqb key) cs.(anonymous_seen)) eqn:He.
  - apply existsb_zeqb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply existsb_zeqb_false in He.
    split; [discriminate | intros H; exfalso; exact (He H)].
Qed.

(** validate_op on OpManager fails iff [src] already in [manager_seen]. *)
Theorem validate_op_manager_conflict_iff : forall cs src,
    validate_op cs (OpManager src) = inl (ManagerConflict src) <->
    In src cs.(manager_seen).
Proof.
  intros cs src. unfold validate_op.
  destruct (existsb (Z.eqb src) cs.(manager_seen)) eqn:He.
  - apply existsb_zeqb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply existsb_zeqb_false in He.
    split; [discriminate | intros H; exfalso; exact (He H)].
Qed.

(** OpNoop always validates without state change. *)
Theorem validate_op_noop_ok : forall cs,
    validate_op cs OpNoop = inr cs.
Proof. intros cs. reflexivity. Qed.

(* =========================================================================
   validate_op extends the appropriate seen list on success
   ========================================================================= *)

Theorem validate_op_consensus_extends : forall cs key cs',
    validate_op cs (OpConsensus key) = inr cs' ->
    cs'.(consensus_seen) = key :: cs.(consensus_seen).
Proof.
  intros cs key cs' H.
  exact (proj1 (proj2 (validate_op_consensus_ok cs key cs' H))).
Qed.

Theorem validate_op_voting_extends : forall cs key cs',
    validate_op cs (OpVoting key) = inr cs' ->
    cs'.(voting_seen) = key :: cs.(voting_seen).
Proof.
  intros cs key cs' H.
  destruct (validate_op_voting_ok cs key cs' H) as [_ [_ [Hv _]]]. exact Hv.
Qed.

Theorem validate_op_anonymous_extends : forall cs key cs',
    validate_op cs (OpAnonymous key) = inr cs' ->
    cs'.(anonymous_seen) = key :: cs.(anonymous_seen).
Proof.
  intros cs key cs' H.
  destruct (validate_op_anonymous_ok cs key cs' H) as [_ [_ [_ [Ha _]]]]. exact Ha.
Qed.

Theorem validate_op_manager_extends : forall cs src cs',
    validate_op cs (OpManager src) = inr cs' ->
    cs'.(manager_seen) = src :: cs.(manager_seen).
Proof.
  intros cs src cs' H.
  destruct (validate_op_manager_ok cs src cs' H) as [_ [_ [_ [_ Hm]]]]. exact Hm.
Qed.

(* =========================================================================
   apply_op conflict characterisation — one theorem per pass
   ========================================================================= *)

(** apply_op on OpConsensus fails iff [key] already applied. *)
Theorem apply_op_consensus_conflict_iff : forall st key,
    apply_op st (OpConsensus key) = None <->
    In key st.(applied_consensus).
Proof.
  intros st key. unfold apply_op.
  destruct (existsb (Z.eqb key) st.(applied_consensus)) eqn:He.
  - apply existsb_zeqb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply existsb_zeqb_false in He.
    split; [discriminate | intros H; exfalso; exact (He H)].
Qed.

(** apply_op on OpVoting fails iff [key] already applied. *)
Theorem apply_op_voting_conflict_iff : forall st key,
    apply_op st (OpVoting key) = None <->
    In key st.(applied_voting).
Proof.
  intros st key. unfold apply_op.
  destruct (existsb (Z.eqb key) st.(applied_voting)) eqn:He.
  - apply existsb_zeqb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply existsb_zeqb_false in He.
    split; [discriminate | intros H; exfalso; exact (He H)].
Qed.

(** apply_op on OpAnonymous fails iff [key] already applied. *)
Theorem apply_op_anonymous_conflict_iff : forall st key,
    apply_op st (OpAnonymous key) = None <->
    In key st.(applied_anonymous).
Proof.
  intros st key. unfold apply_op.
  destruct (existsb (Z.eqb key) st.(applied_anonymous)) eqn:He.
  - apply existsb_zeqb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply existsb_zeqb_false in He.
    split; [discriminate | intros H; exfalso; exact (He H)].
Qed.

(** apply_op on OpManager fails iff [src] already applied. *)
Theorem apply_op_manager_conflict_iff : forall st src,
    apply_op st (OpManager src) = None <->
    In src st.(applied_managers).
Proof.
  intros st src. unfold apply_op.
  destruct (existsb (Z.eqb src) st.(applied_managers)) eqn:He.
  - apply existsb_zeqb_true in He.
    split; [intros _; exact He | intros _; reflexivity].
  - apply existsb_zeqb_false in He.
    split; [discriminate | intros H; exfalso; exact (He H)].
Qed.

(** OpNoop always applies without state change. *)
Theorem apply_op_noop_ok : forall st,
    apply_op st OpNoop = Some st.
Proof. intros st. reflexivity. Qed.

(* =========================================================================
   validate_all / apply_all structural properties
   ========================================================================= *)

(** [validate_all] on the empty list is always [inr cs]. *)
Theorem validate_all_nil : forall cs,
    validate_all cs [] = inr cs.
Proof. intros cs. reflexivity. Qed.

(** [apply_all] on the empty list is always [Some st]. *)
Theorem apply_all_nil : forall st,
    apply_all st [] = Some st.
Proof. intros st. reflexivity. Qed.

(** The empty list is always co-valid. *)
Theorem co_valid_nil : co_valid [].
Proof. exists empty_cs. reflexivity. Qed.

(** The empty list is always safe to apply. *)
Theorem safe_to_apply_nil : safe_to_apply [].
Proof. exists empty_as. reflexivity. Qed.

(** If [validate_all] succeeds on [ops1 ++ ops2], then it also succeeds on [ops2]
    starting from the state produced by [ops1]. *)
Theorem validate_all_suffix_ok : forall ops1 ops2 cs,
    (exists cs', validate_all cs (ops1 ++ ops2) = inr cs') ->
    exists cs1, validate_all cs ops1 = inr cs1 /\
                exists cs', validate_all cs1 ops2 = inr cs'.
Proof.
  induction ops1 as [| op rest IH].
  - intros ops2 cs [cs' Hv]. simpl in Hv.
    exists cs. split; [reflexivity | exists cs'; exact Hv].
  - intros ops2 cs [cs' Hv].
    simpl in Hv |- *.
    destruct (validate_op cs op) as [e | cs1] eqn:Hop; [discriminate|].
    destruct (IH ops2 cs1 (ex_intro _ cs' Hv)) as [cs1' [Hv1 Hv2]].
    exists cs1'. split; [rewrite Hv1; reflexivity | exact Hv2].
Qed.
