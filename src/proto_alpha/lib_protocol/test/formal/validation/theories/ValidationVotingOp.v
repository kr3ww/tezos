(** ValidationVotingOp — SUPERSEDED.

    Voting preconditions (period kind, voting power > 0) have been merged
    into the main model in ValidationTypes.v.  Excluded from _CoqProject.

    Original content below (no longer compiled):

    This theory formalised the per-operation checks that [validate.ml]
    performs for voting operations (proposals and ballot) beyond the
    conflict restriction already captured in [ValidationTypes], and proved
    that recording a vote always succeeds when those checks pass.

    [validate.ml] checks two preconditions for every voting operation:

      (1) Period kind — a [proposals] operation is only valid in the
          [Proposal] period; a [ballot] operation is only valid in the
          [Exploration] or [Promotion] period.

      (2) Voting power — the delegate must have strictly positive voting
          power (rolls) in the current period.  A delegate with zero rolls
          has no standing to vote and is rejected.

    [apply.ml] then records the vote unconditionally:
      - For proposals: the delegate's rolls are added to the proposal tally.
      - For ballot:    the delegate's rolls are added to the ballot tally.

    Main theorem [validate_voting_ok]:
      If both preconditions hold for a voting operation, then:
        (a) the relevant tally increases by exactly the delegate's voting power,
        (b) the other tally is unchanged,
        (c) the tally state remains well-formed (non-negative counts).

    Batch theorem [validate_voting_batch_ok]:
      For a sequence of voting operations each validated against the current
      period and the respective delegate's power, all tallies are well-formed
      and strictly non-decreasing after the batch.
*)

From ValidationSpec Require Import ValidationTypes.
From Stdlib Require Import ZArith List Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   Period kinds
   ========================================================================= *)

(** The five voting period kinds in the Tezos governance cycle. *)
Inductive period_kind : Type :=
  | Proposal    (** proposals may be submitted *)
  | Exploration (** ballots on the leading proposal *)
  | Cooldown    (** no votes allowed *)
  | Promotion   (** second ballot round *)
  | Adoption.   (** no votes allowed *)

(* =========================================================================
   Voting operation subkind
   ========================================================================= *)

(** The two kinds of voting operation.  Each is valid only in specific periods. *)
Inductive voting_op : Type :=
  | VotingProposals   (** valid only in [Proposal] period *)
  | VotingBallot.     (** valid in [Exploration] or [Promotion] period *)

(* =========================================================================
   Voting power and tally state
   ========================================================================= *)

(** Delegate voting power, measured in rolls.  Must be strictly positive for
    the delegate to participate. *)
Definition voting_power := Z.

(** Block-level voting tally: cumulative rolls counted per vote type. *)
Record voting_tally := {
  proposal_rolls : Z;   (** total rolls counted toward proposal votes *)
  ballot_rolls   : Z;   (** total rolls counted in ballot votes *)
}.

Definition empty_tally : voting_tally :=
  {| proposal_rolls := 0; ballot_rolls := 0 |}.

(** Well-formed tally: both counts are non-negative. *)
Definition wf_tally (t : voting_tally) : Prop :=
  0 <= t.(proposal_rolls) /\ 0 <= t.(ballot_rolls).

(* =========================================================================
   Validation precondition
   ========================================================================= *)

(** [validate_voting_pre period power op]: the two checks that [validate.ml]
    performs for voting operations.  Both must hold before the delegate's
    key is inserted into [voting_seen] and the vote is recorded. *)
Definition validate_voting_pre
    (period : period_kind)
    (power  : voting_power)
    (op     : voting_op) : Prop :=
  (* (1) Delegate has strictly positive voting power. *)
  0 < power /\
  (* (2) The current period permits this kind of voting operation. *)
  match op with
  | VotingProposals => period = Proposal
  | VotingBallot    => period = Exploration \/ period = Promotion
  end.

(* =========================================================================
   Vote application — total function
   ========================================================================= *)

(** [apply_voting_op power t op]: add the delegate's rolls to the appropriate
    tally.  This is a *total* function: it never fails.  The precondition
    ensures the results are well-formed. *)
Definition apply_voting_op
    (power : voting_power)
    (t     : voting_tally)
    (op    : voting_op)
    : voting_tally :=
  match op with
  | VotingProposals =>
      {| proposal_rolls := t.(proposal_rolls) + power;
         ballot_rolls   := t.(ballot_rolls) |}
  | VotingBallot =>
      {| proposal_rolls := t.(proposal_rolls);
         ballot_rolls   := t.(ballot_rolls) + power |}
  end.

(* =========================================================================
   Main theorem — single operation
   ========================================================================= *)

(** If both preconditions hold, then after recording the vote:
    (a) the tally state is well-formed,
    (b) the relevant tally increased by exactly the delegate's voting power,
    (c) the other tally is unchanged. *)
Theorem validate_voting_ok :
    forall (period : period_kind) (power : voting_power) (op : voting_op)
           (t : voting_tally),
    wf_tally t ->
    validate_voting_pre period power op ->
    let t' := apply_voting_op power t op in
    wf_tally t' /\
    match op with
    | VotingProposals =>
        t'.(proposal_rolls) = t.(proposal_rolls) + power /\
        t'.(ballot_rolls)   = t.(ballot_rolls)
    | VotingBallot =>
        t'.(ballot_rolls)   = t.(ballot_rolls)   + power /\
        t'.(proposal_rolls) = t.(proposal_rolls)
    end.
Proof.
  intros period power op t [Hpr Hbr] [Hpower Hperiod].
  destruct op; unfold apply_voting_op, wf_tally; simpl; repeat split; lia.
Qed.

(* =========================================================================
   Batch theorem — list of voting operations
   ========================================================================= *)

(** A per-operation precondition for a list of voting operations.
    Each operation is validated against the same period but its own power. *)
Fixpoint validate_voting_list_pre
    (period : period_kind)
    (ops    : list (voting_power * voting_op))
    : Prop :=
  match ops with
  | [] => True
  | (power, op) :: rest =>
      validate_voting_pre period power op /\
      validate_voting_list_pre period rest
  end.

(** Apply a sequence of votes, threading the tally. *)
Fixpoint apply_voting_ops
    (t    : voting_tally)
    (ops  : list (voting_power * voting_op))
    : voting_tally :=
  match ops with
  | [] => t
  | (power, op) :: rest =>
      apply_voting_ops (apply_voting_op power t op) rest
  end.

(** If all operations in the list satisfy their preconditions, the final
    tally is well-formed and all counts are non-decreasing. *)
Theorem validate_voting_batch_ok :
    forall (period : period_kind)
           (ops : list (voting_power * voting_op))
           (t : voting_tally),
    wf_tally t ->
    validate_voting_list_pre period ops ->
    wf_tally (apply_voting_ops t ops).
Proof.
  induction ops as [| [power op] rest IH].
  - intros t Hwf _. simpl. exact Hwf.
  - intros t Hwf [Hpre Hrest].
    simpl.
    destruct (validate_voting_ok _ power op t Hwf Hpre) as [Hwf' _].
    apply IH; assumption.
Qed.

(* =========================================================================
   Monotonicity — tallies never decrease
   ========================================================================= *)

(** [apply_voting_op] never decreases either tally (since power > 0). *)
Lemma apply_voting_op_monotone :
    forall power t op,
    0 < power ->
    t.(proposal_rolls) <= (apply_voting_op power t op).(proposal_rolls) /\
    t.(ballot_rolls)   <= (apply_voting_op power t op).(ballot_rolls).
Proof.
  intros power t op Hpower.
  destruct op; simpl; split; lia.
Qed.

(** After a full batch, all tallies are ≥ the initial tallies. *)
Theorem apply_voting_batch_monotone :
    forall period ops t,
    validate_voting_list_pre period ops ->
    t.(proposal_rolls) <= (apply_voting_ops t ops).(proposal_rolls) /\
    t.(ballot_rolls)   <= (apply_voting_ops t ops).(ballot_rolls).
Proof.
  induction ops as [| [power op] rest IH].
  - intros t _. simpl. split; lia.
  - intros t [Hpre Hrest].
    simpl.
    destruct Hpre as [Hpower _].
    destruct (apply_voting_op_monotone power t op Hpower) as [Hpr Hbr].
    destruct (IH (apply_voting_op power t op) Hrest) as [Hpr' Hbr'].
    split; lia.
Qed.

(* =========================================================================
   Relationship to conflict model (ValidationTypes)
   ========================================================================= *)

(** A voting operation's conflict key is the delegate's address.  If the
    conflict state does not already contain the key and the per-operation
    preconditions hold, then both [validate_op] and [apply_voting_op]
    succeed. *)
Theorem validate_op_and_voting_ok :
    forall (cs cs' : conflict_state) (key : address)
           (period : period_kind) (power : voting_power) (op : voting_op)
           (t : voting_tally),
    validate_op cs (OpVoting key) = inr cs' ->
    wf_tally t ->
    validate_voting_pre period power op ->
    let t' := apply_voting_op power t op in
    wf_tally t' /\
    cs'.(voting_seen) = key :: cs.(voting_seen).
Proof.
  intros cs cs' key period power op t Hconflict Hwf Hpre.
  destruct (validate_voting_ok period power op t Hwf Hpre) as [Hwf' _].
  split; [exact Hwf' |].
  apply validate_op_voting_ok in Hconflict.
  exact (proj1 (proj2 (proj2 Hconflict))).
Qed.
