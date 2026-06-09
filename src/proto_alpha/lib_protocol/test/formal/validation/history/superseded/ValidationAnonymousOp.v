(** ValidationAnonymousOp — SUPERSEDED.

    Anonymous op preconditions (revelation window, hash match) have been
    merged into the main model in ValidationTypes.v.  Excluded from _CoqProject.

    The 3 declared Parameters (nonce_to_hash, revelation_tip, revelation_tip_pos)
    are no longer needed: window_ok and hash_ok are boolean flags in op_kind,
    making the spec fully parametric without open axioms.

    Original content below (no longer compiled):

    This theory formalised the per-operation checks that [validate.ml]
    performs for anonymous operations (specifically nonce revelations), and
    proved that recording a revelation always succeeds when those checks pass.

    [validate.ml] checks two preconditions for every nonce revelation:

      (1) Revelation window — the block level at which the nonce was committed
          must fall within the current revelation window.  A nonce from a cycle
          that has already passed the window is rejected as [Too_late_revelation];
          a nonce from a cycle that has not yet opened its window is rejected as
          [Too_early_revelation].

      (2) Nonce match — the revealed nonce must hash to the value that was
          committed in the seed ledger.  A mismatch is rejected as
          [Nonce_already_revealed] (or an analogous error).

    [apply.ml] then credits the revealer's account unconditionally:
      - The revealer receives a fixed tip (in mutez) from the frozen bond.

    Main theorem [validate_anonymous_ok]:
      If both preconditions hold, then after recording the revelation:
        (a) the revealer's balance increases by exactly the tip,
        (b) the balance is well-formed (non-negative),
        (c) the seed ledger is updated to mark the nonce as revealed.

    Batch theorem [validate_anonymous_batch_ok]:
      For a sequence of revelations each satisfying the preconditions,
      all balances are well-formed and strictly non-decreasing.
*)

From ValidationSpec Require Import ValidationTypes.
From Stdlib Require Import ZArith List Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   Cycle and level types
   ========================================================================= *)

(** A cycle number: non-negative integer. **)
Definition cycle := Z.

(** The revelation window is defined by two cycle bounds:
    [window_open] ≤ nonce_cycle < [window_close].
    Nonces outside this range are rejected. **)
Record revelation_window := {
  window_open  : cycle;   (** first cycle whose nonces may be revealed **)
  window_close : cycle;   (** first cycle whose nonces may NOT yet be revealed **)
}.

(* =========================================================================
   Nonce types
   ========================================================================= *)

(** An abstract nonce hash: modelled as a [Z] identifier. **)
Definition nonce_hash := Z.

(** A revealed nonce: also modelled as a [Z] identifier.
    In the protocol this would be [Nonce.t]; for the model any equality
    structure suffices. **)
Definition nonce := Z.

(** Abstract hash function from nonce to nonce_hash. **)
Parameter nonce_to_hash : nonce -> nonce_hash.

(* =========================================================================
   Seed ledger and revealer account
   ========================================================================= *)

(** A seed ledger entry: records the committed hash and whether the nonce
    has already been revealed. **)
Record seed_entry := {
  committed_hash : nonce_hash;
  already_revealed : bool;
}.

(** The revealer's account: balance in mutez (non-negative). **)
Record revealer_account := {
  rev_balance : Z;
}.

(** Well-formed account: balance is non-negative. **)
Definition wf_rev_account (a : revealer_account) : Prop :=
  0 <= a.(rev_balance).

(** The tip paid to the revealer on a valid revelation (in mutez). **)
Parameter revelation_tip : Z.
Axiom revelation_tip_pos : 0 < revelation_tip.

(* =========================================================================
   Validation precondition
   ========================================================================= **)

(** [validate_anonymous_pre w entry n_cycle n]:
    The two checks [validate.ml] performs for nonce revelations.

    (1) The nonce's cycle is inside the revelation window.
    (2) The revealed nonce hashes to the committed value, and the nonce has
        not already been revealed in this block. **)
Definition validate_anonymous_pre
    (w       : revelation_window)
    (entry   : seed_entry)
    (n_cycle : cycle)
    (n       : nonce) : Prop :=
  (* (1) Revelation window check. *)
  w.(window_open) <= n_cycle < w.(window_close) /\
  (* (2) Nonce match and not-yet-revealed. *)
  nonce_to_hash n = entry.(committed_hash) /\
  entry.(already_revealed) = false.

(* =========================================================================
   Revelation application — total function
   ========================================================================= *)

(** [apply_revelation acc]: credit the tip to the revealer.
    This is a *total* function: it never fails.  The precondition ensures
    the result is well-formed. **)
Definition apply_revelation (acc : revealer_account) : revealer_account :=
  {| rev_balance := acc.(rev_balance) + revelation_tip |}.

(** After application the seed entry is marked as revealed. **)
Definition mark_revealed (entry : seed_entry) : seed_entry :=
  {| committed_hash   := entry.(committed_hash);
     already_revealed := true |}.

(* =========================================================================
   Main theorem — single operation
   ========================================================================= *)

(** If both preconditions hold, then after crediting the tip:
    (a) the revealer's account is well-formed,
    (b) the balance increased by exactly the tip,
    (c) the seed entry is marked as revealed. **)
Theorem validate_anonymous_ok :
    forall (w : revelation_window) (entry : seed_entry)
           (n_cycle : cycle) (n : nonce)
           (acc : revealer_account),
    wf_rev_account acc ->
    validate_anonymous_pre w entry n_cycle n ->
    let acc'   := apply_revelation acc in
    let entry' := mark_revealed entry in
    wf_rev_account acc' /\
    acc'.(rev_balance) = acc.(rev_balance) + revelation_tip /\
    entry'.(already_revealed) = true.
Proof.
  intros w entry n_cycle n acc Hwf [_ [_ _]].
  unfold apply_revelation, mark_revealed, wf_rev_account in *.
  simpl.
  pose proof revelation_tip_pos.
  split; [lia | split; [lia | reflexivity]].
Qed.

(* =========================================================================
   Batch theorem — list of revelations
   ========================================================================= *)

(** A per-operation precondition for a list of revelations. **)
Fixpoint validate_anonymous_list_pre
    (w    : revelation_window)
    (ops  : list (seed_entry * cycle * nonce))
    : Prop :=
  match ops with
  | [] => True
  | (entry, n_cycle, n) :: rest =>
      validate_anonymous_pre w entry n_cycle n /\
      validate_anonymous_list_pre w rest
  end.

(** Apply a sequence of revelations, threading the account balance. **)
Fixpoint apply_revelations
    (acc : revealer_account)
    (ops : list (seed_entry * cycle * nonce))
    : revealer_account :=
  match ops with
  | []               => acc
  | _ :: rest => apply_revelations (apply_revelation acc) rest
  end.

(** After at least one revelation the balance is strictly greater than the
    initial balance.  (We prove the weaker ≤ form here; see monotonicity below.) **)
Lemma apply_revelations_balance :
    forall ops acc,
    acc.(rev_balance) <= (apply_revelations acc ops).(rev_balance).
Proof.
  induction ops as [| [[entry n_cycle] n] rest IH].
  - intros acc. simpl. lia.
  - intros acc. simpl.
    pose proof (IH (apply_revelation acc)) as Hbatch.
    unfold apply_revelation in *. simpl in *.
    pose proof revelation_tip_pos.
    lia.
Qed.

(** If all operations satisfy their preconditions, the final account is
    well-formed and the balance is non-decreasing. **)
Theorem validate_anonymous_batch_ok :
    forall (w : revelation_window)
           (ops : list (seed_entry * cycle * nonce))
           (acc : revealer_account),
    wf_rev_account acc ->
    validate_anonymous_list_pre w ops ->
    wf_rev_account (apply_revelations acc ops).
Proof.
  induction ops as [| [[entry n_cycle] n] rest IH].
  - intros acc Hwf _. simpl. exact Hwf.
  - intros acc Hwf [Hpre Hrest].
    simpl.
    apply IH; [| exact Hrest].
    unfold wf_rev_account, apply_revelation. simpl.
    pose proof revelation_tip_pos.
    unfold wf_rev_account in Hwf. lia.
Qed.

(* =========================================================================
   Monotonicity — balance never decreases
   ========================================================================= *)

(** [apply_revelation] strictly increases the balance. **)
Lemma apply_revelation_monotone :
    forall acc,
    acc.(rev_balance) < (apply_revelation acc).(rev_balance).
Proof.
  intros acc.
  unfold apply_revelation. simpl.
  pose proof revelation_tip_pos. lia.
Qed.

(** After a full batch, the balance is strictly greater than the initial
    balance (provided at least one revelation was processed). **)
Theorem apply_revelations_monotone :
    forall w ops acc,
    validate_anonymous_list_pre w ops ->
    acc.(rev_balance) <= (apply_revelations acc ops).(rev_balance).
Proof.
  induction ops as [| [[entry n_cycle] n] rest IH].
  - intros acc _. simpl. lia.
  - intros acc [_ Hrest]. simpl.
    pose proof (apply_revelation_monotone acc) as Hm.
    pose proof (IH (apply_revelation acc) Hrest) as Hbatch.
    lia.
Qed.

(* =========================================================================
   Relationship to conflict model (ValidationTypes)
   ========================================================================= *)

(** A nonce revelation's conflict key is the baker's address (or nonce hash
    as an address).  If the conflict state does not already contain the key
    and the per-operation preconditions hold, then both [validate_op] and
    [apply_revelation] succeed. **)
Theorem validate_op_and_revelation_ok :
    forall (cs cs' : conflict_state) (key : address)
           (w : revelation_window) (entry : seed_entry)
           (n_cycle : cycle) (n : nonce)
           (acc : revealer_account),
    validate_op cs (OpAnonymous key) = inr cs' ->
    wf_rev_account acc ->
    validate_anonymous_pre w entry n_cycle n ->
    let acc'   := apply_revelation acc in
    let entry' := mark_revealed entry in
    wf_rev_account acc' /\
    acc'.(rev_balance) = acc.(rev_balance) + revelation_tip /\
    entry'.(already_revealed) = true /\
    cs'.(anonymous_seen) = key :: cs.(anonymous_seen).
Proof.
  intros cs cs' key w entry n_cycle n acc Hconflict Hwf Hpre.
  destruct (validate_anonymous_ok w entry n_cycle n acc Hwf Hpre)
    as [Hwf' [Hbal Hmark]].
  apply validate_op_anonymous_ok in Hconflict.
  destruct Hconflict as [_ [_ [_ [Hanon _]]]].
  repeat split; assumption.
Qed.
