(** ValidationTypes — Abstract model of validate.ml / apply.ml.

    Core safety property (from validate.mli):
    "applying any subset of validated operations should always succeed."

    Four-pass model mirroring validate.ml's four conflict states:
    - [consensus_seen]   tracks attested (slot,level,round) keys.
    - [voting_seen]      tracks delegate keys that have proposed/balloted.
    - [anonymous_seen]   tracks nonce/VDF/denunciation keys.
    - [manager_seen]     tracks manager sources (1M restriction).

    Each op_kind carries a [key : address] that must be unique within
    its pass.  OpNoop never conflicts.

    Conservation invariant:
      [validate_all empty_cs ops = inr _  →  apply_all empty_as ops = Some _]
    proved in ValidationProofs.v.
*)

From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   Addresses and operation kinds
   ========================================================================= *)

Definition address := Z.

(** Five operation kinds; each non-noop kind carries a [key] that must be
    unique within its pass to avoid a conflict. *)
Inductive op_kind : Type :=
  | OpConsensus  (key : address)   (* attestation / preattestation — slot key *)
  | OpVoting     (key : address)   (* proposals / ballot — delegate key *)
  | OpAnonymous  (key : address)   (* double-baking evidence, nonce, VDF — event key *)
  | OpManager    (src : address)   (* manager op — subject to 1M restriction *)
  | OpNoop.

(* =========================================================================
   Conflict state — one seen list per pass
   ========================================================================= *)

Record conflict_state := {
  consensus_seen   : list address;
  voting_seen      : list address;
  anonymous_seen   : list address;
  manager_seen     : list address;
}.

Definition empty_cs : conflict_state :=
  {| consensus_seen := []; voting_seen := [];
     anonymous_seen := []; manager_seen := [] |}.

(* =========================================================================
   Apply state — one applied list per pass
   ========================================================================= *)

Record apply_state := {
  applied_consensus   : list address;
  applied_voting      : list address;
  applied_anonymous   : list address;
  applied_managers    : list address;
}.

Definition empty_as : apply_state :=
  {| applied_consensus := []; applied_voting := [];
     applied_anonymous := []; applied_managers := [] |}.

(* =========================================================================
   Error type
   ========================================================================= *)

Inductive validate_error : Type :=
  | ConsensusConflict  (key : address)
  | VotingConflict     (key : address)
  | AnonymousConflict  (key : address)
  | ManagerConflict    (src : address).

Definition vres A := sum validate_error A.

(* =========================================================================
   Single-operation validation
   ========================================================================= *)

(** [validate_op cs op]: check [op] against the per-pass uniqueness
    restriction.  Each pass maintains its own seen list; a duplicate key
    within a pass is an error. *)
Definition validate_op (cs : conflict_state) (op : op_kind) : vres conflict_state :=
  match op with
  | OpConsensus key =>
      if existsb (Z.eqb key) cs.(consensus_seen)
      then inl (ConsensusConflict key)
      else inr {| consensus_seen  := key :: cs.(consensus_seen);
                  voting_seen      := cs.(voting_seen);
                  anonymous_seen   := cs.(anonymous_seen);
                  manager_seen     := cs.(manager_seen) |}
  | OpVoting key =>
      if existsb (Z.eqb key) cs.(voting_seen)
      then inl (VotingConflict key)
      else inr {| consensus_seen  := cs.(consensus_seen);
                  voting_seen      := key :: cs.(voting_seen);
                  anonymous_seen   := cs.(anonymous_seen);
                  manager_seen     := cs.(manager_seen) |}
  | OpAnonymous key =>
      if existsb (Z.eqb key) cs.(anonymous_seen)
      then inl (AnonymousConflict key)
      else inr {| consensus_seen  := cs.(consensus_seen);
                  voting_seen      := cs.(voting_seen);
                  anonymous_seen   := key :: cs.(anonymous_seen);
                  manager_seen     := cs.(manager_seen) |}
  | OpManager src =>
      if existsb (Z.eqb src) cs.(manager_seen)
      then inl (ManagerConflict src)
      else inr {| consensus_seen  := cs.(consensus_seen);
                  voting_seen      := cs.(voting_seen);
                  anonymous_seen   := cs.(anonymous_seen);
                  manager_seen     := src :: cs.(manager_seen) |}
  | OpNoop => inr cs
  end.

(* =========================================================================
   Single-operation application
   ========================================================================= *)

(** [apply_op st op]: apply [op] to [st].
    Returns [None] only when a key is repeated within its pass.
    Mirrors the post-validate application in [apply.ml]. *)
Definition apply_op (st : apply_state) (op : op_kind) : option apply_state :=
  match op with
  | OpConsensus key =>
      if existsb (Z.eqb key) st.(applied_consensus)
      then None
      else Some {| applied_consensus := key :: st.(applied_consensus);
                   applied_voting    := st.(applied_voting);
                   applied_anonymous := st.(applied_anonymous);
                   applied_managers  := st.(applied_managers) |}
  | OpVoting key =>
      if existsb (Z.eqb key) st.(applied_voting)
      then None
      else Some {| applied_consensus := st.(applied_consensus);
                   applied_voting    := key :: st.(applied_voting);
                   applied_anonymous := st.(applied_anonymous);
                   applied_managers  := st.(applied_managers) |}
  | OpAnonymous key =>
      if existsb (Z.eqb key) st.(applied_anonymous)
      then None
      else Some {| applied_consensus := st.(applied_consensus);
                   applied_voting    := st.(applied_voting);
                   applied_anonymous := key :: st.(applied_anonymous);
                   applied_managers  := st.(applied_managers) |}
  | OpManager src =>
      if existsb (Z.eqb src) st.(applied_managers)
      then None
      else Some {| applied_consensus := st.(applied_consensus);
                   applied_voting    := st.(applied_voting);
                   applied_anonymous := st.(applied_anonymous);
                   applied_managers  := src :: st.(applied_managers) |}
  | OpNoop => Some st
  end.

(* =========================================================================
   List folds
   ========================================================================= *)

Fixpoint validate_all (cs : conflict_state) (ops : list op_kind) : vres conflict_state :=
  match ops with
  | [] => inr cs
  | op :: rest =>
      match validate_op cs op with
      | inl e => inl e
      | inr cs' => validate_all cs' rest
      end
  end.

Fixpoint apply_all (st : apply_state) (ops : list op_kind) : option apply_state :=
  match ops with
  | [] => Some st
  | op :: rest =>
      match apply_op st op with
      | None => None
      | Some st' => apply_all st' rest
      end
  end.

(* =========================================================================
   Key extractors — one per pass
   ========================================================================= *)

Fixpoint extract_consensus (ops : list op_kind) : list address :=
  match ops with
  | [] => []
  | OpConsensus key :: rest => key :: extract_consensus rest
  | _ :: rest => extract_consensus rest
  end.

Fixpoint extract_voting (ops : list op_kind) : list address :=
  match ops with
  | [] => []
  | OpVoting key :: rest => key :: extract_voting rest
  | _ :: rest => extract_voting rest
  end.

Fixpoint extract_anonymous (ops : list op_kind) : list address :=
  match ops with
  | [] => []
  | OpAnonymous key :: rest => key :: extract_anonymous rest
  | _ :: rest => extract_anonymous rest
  end.

Fixpoint extract_managers (ops : list op_kind) : list address :=
  match ops with
  | [] => []
  | OpManager src :: rest => src :: extract_managers rest
  | _ :: rest => extract_managers rest
  end.

(* =========================================================================
   Invariants
   ========================================================================= *)

(** [co_valid ops]: the list can be fully validated (no per-pass conflicts). *)
Definition co_valid (ops : list op_kind) : Prop :=
  exists cs, validate_all empty_cs ops = inr cs.

(** [safe_to_apply ops]: the list can be fully applied. *)
Definition safe_to_apply (ops : list op_kind) : Prop :=
  exists st, apply_all empty_as ops = Some st.

(* =========================================================================
   Membership helper lemmas
   ========================================================================= *)

Lemma existsb_zeqb_true : forall (l : list address) k,
    existsb (Z.eqb k) l = true <-> In k l.
Proof.
  intros l k. rewrite existsb_exists. split.
  - intros [x [Hin Heq]]. apply Z.eqb_eq in Heq. subst. exact Hin.
  - intros Hin. exists k. split; [exact Hin | apply Z.eqb_refl].
Qed.

Lemma existsb_zeqb_false : forall (l : list address) k,
    existsb (Z.eqb k) l = false <-> ~ In k l.
Proof.
  intros l k. split.
  - intros H Hin.
    apply existsb_zeqb_true in Hin. rewrite H in Hin. discriminate.
  - intros Hni.
    destruct (existsb (Z.eqb k) l) eqn:E.
    + apply existsb_zeqb_true in E. exfalso. exact (Hni E).
    + reflexivity.
Qed.

(* =========================================================================
   Per-operation lemmas
   ========================================================================= *)

(** validate_op success on OpConsensus key: key not yet seen, cs updated. *)
Lemma validate_op_consensus_ok : forall cs key cs',
    validate_op cs (OpConsensus key) = inr cs' ->
    ~ In key cs.(consensus_seen) /\
    cs'.(consensus_seen) = key :: cs.(consensus_seen) /\
    cs'.(voting_seen)    = cs.(voting_seen) /\
    cs'.(anonymous_seen) = cs.(anonymous_seen) /\
    cs'.(manager_seen)   = cs.(manager_seen).
Proof.
  intros cs key cs' H. unfold validate_op in H.
  destruct (existsb (Z.eqb key) cs.(consensus_seen)) eqn:He; [discriminate|].
  apply existsb_zeqb_false in He. injection H as H. subst.
  repeat split; exact He || reflexivity.
Qed.

(** validate_op success on OpVoting key: key not yet seen, cs updated. *)
Lemma validate_op_voting_ok : forall cs key cs',
    validate_op cs (OpVoting key) = inr cs' ->
    ~ In key cs.(voting_seen) /\
    cs'.(consensus_seen) = cs.(consensus_seen) /\
    cs'.(voting_seen)    = key :: cs.(voting_seen) /\
    cs'.(anonymous_seen) = cs.(anonymous_seen) /\
    cs'.(manager_seen)   = cs.(manager_seen).
Proof.
  intros cs key cs' H. unfold validate_op in H.
  destruct (existsb (Z.eqb key) cs.(voting_seen)) eqn:He; [discriminate|].
  apply existsb_zeqb_false in He. injection H as H. subst.
  repeat split; exact He || reflexivity.
Qed.

(** validate_op success on OpAnonymous key: key not yet seen, cs updated. *)
Lemma validate_op_anonymous_ok : forall cs key cs',
    validate_op cs (OpAnonymous key) = inr cs' ->
    ~ In key cs.(anonymous_seen) /\
    cs'.(consensus_seen) = cs.(consensus_seen) /\
    cs'.(voting_seen)    = cs.(voting_seen) /\
    cs'.(anonymous_seen) = key :: cs.(anonymous_seen) /\
    cs'.(manager_seen)   = cs.(manager_seen).
Proof.
  intros cs key cs' H. unfold validate_op in H.
  destruct (existsb (Z.eqb key) cs.(anonymous_seen)) eqn:He; [discriminate|].
  apply existsb_zeqb_false in He. injection H as H. subst.
  repeat split; exact He || reflexivity.
Qed.

(** validate_op success on OpManager src: src not yet seen, cs updated. *)
Lemma validate_op_manager_ok : forall cs src cs',
    validate_op cs (OpManager src) = inr cs' ->
    ~ In src cs.(manager_seen) /\
    cs'.(consensus_seen) = cs.(consensus_seen) /\
    cs'.(voting_seen)    = cs.(voting_seen) /\
    cs'.(anonymous_seen) = cs.(anonymous_seen) /\
    cs'.(manager_seen)   = src :: cs.(manager_seen).
Proof.
  intros cs src cs' H. unfold validate_op in H.
  destruct (existsb (Z.eqb src) cs.(manager_seen)) eqn:He; [discriminate|].
  apply existsb_zeqb_false in He. injection H as H. subst.
  repeat split; exact He || reflexivity.
Qed.

(** apply_op success on OpManager src: src not yet applied, st updated. *)
Lemma apply_op_manager_ok : forall st src st',
    apply_op st (OpManager src) = Some st' ->
    ~ In src st.(applied_managers) /\
    st'.(applied_managers) = src :: st.(applied_managers).
Proof.
  intros st src st' H. unfold apply_op in H.
  destruct (existsb (Z.eqb src) st.(applied_managers)) eqn:He; [discriminate|].
  apply existsb_zeqb_false in He. injection H as H. subst.
  split; [exact He | reflexivity].
Qed.

(** apply_op success on OpConsensus key: key not yet applied, st updated. **)
Lemma apply_op_consensus_ok : forall st key st',
    apply_op st (OpConsensus key) = Some st' ->
    ~ In key st.(applied_consensus) /\
    st'.(applied_consensus) = key :: st.(applied_consensus) /\
    st'.(applied_voting)    = st.(applied_voting) /\
    st'.(applied_anonymous) = st.(applied_anonymous) /\
    st'.(applied_managers)  = st.(applied_managers).
Proof.
  intros st key st' H. unfold apply_op in H.
  destruct (existsb (Z.eqb key) st.(applied_consensus)) eqn:He; [discriminate|].
  apply existsb_zeqb_false in He. injection H as H. subst.
  repeat split; exact He || reflexivity.
Qed.

(** apply_op success on OpVoting key: key not yet applied, st updated. **)
Lemma apply_op_voting_ok : forall st key st',
    apply_op st (OpVoting key) = Some st' ->
    ~ In key st.(applied_voting) /\
    st'.(applied_consensus) = st.(applied_consensus) /\
    st'.(applied_voting)    = key :: st.(applied_voting) /\
    st'.(applied_anonymous) = st.(applied_anonymous) /\
    st'.(applied_managers)  = st.(applied_managers).
Proof.
  intros st key st' H. unfold apply_op in H.
  destruct (existsb (Z.eqb key) st.(applied_voting)) eqn:He; [discriminate|].
  apply existsb_zeqb_false in He. injection H as H. subst.
  repeat split; exact He || reflexivity.
Qed.

(** apply_op success on OpAnonymous key: key not yet applied, st updated. **)
Lemma apply_op_anonymous_ok : forall st key st',
    apply_op st (OpAnonymous key) = Some st' ->
    ~ In key st.(applied_anonymous) /\
    st'.(applied_consensus) = st.(applied_consensus) /\
    st'.(applied_voting)    = st.(applied_voting) /\
    st'.(applied_anonymous) = key :: st.(applied_anonymous) /\
    st'.(applied_managers)  = st.(applied_managers).
Proof.
  intros st key st' H. unfold apply_op in H.
  destruct (existsb (Z.eqb key) st.(applied_anonymous)) eqn:He; [discriminate|].
  apply existsb_zeqb_false in He. injection H as H. subst.
  repeat split; exact He || reflexivity.
Qed.
