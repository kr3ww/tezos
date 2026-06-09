(** ValidationManagerOp — SUPERSEDED.

    The manager fee-payment preconditions (counter, balance, gas) have been
    merged into the main model in ValidationTypes.v.  [validate_op] and
    [apply_op] now check all three conditions and perform the real state
    transitions (fee deduction, counter increment, gas consumption).

    This file is retained for reference only; it is excluded from _CoqProject
    and is NOT compiled.  The key theorem that supersedes this file is
    [validate_apply_step_agree] in ValidationProofs.v.

    Original content below (no longer compiled):

    [validate.ml] checks three preconditions for every manager operation
    before inserting its source into [manager_seen]:

      (1) Counter correctness  — op.counter = account.counter + 1
          Ensures replay protection: each source can submit at most one
          operation per block with the expected sequence number.

      (2) Balance sufficiency  — 0 ≤ op.fee ≤ account.balance
          Guarantees that the baker can collect the announced fee.
          The fee is deducted unconditionally at application time,
          regardless of whether the operation's content succeeds.

      (3) Gas announcement     — 0 ≤ op.gas_limit ≤ block.gas_remaining
          Ensures the announced gas fits in the remaining block budget.
          The block gas budget is consumed by gas_limit at application time.

    [apply.ml] then performs fee payment unconditionally:
      - account.balance ← account.balance - op.fee
      - account.counter ← account.counter + 1
      - block.gas_remaining ← block.gas_remaining - op.gas_limit

    Main theorem [validate_manager_fee_ok]:
      If all three preconditions hold for a manager operation, then:
        (a) balance after fee deduction is non-negative,
        (b) counter is correctly incremented, and
        (c) block gas remaining after consumption is non-negative.

    In other words: fee payment is a *total* function on validated inputs.

    Batch theorem [validate_manager_batch_fee_ok]:
      For a sequence of manager operations validated against a chain of
      account / gas states, all fee payments succeed and the final state
      satisfies the same non-negativity invariants.
*)

From ValidationSpec Require Import ValidationTypes.
From Stdlib Require Import ZArith List Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   Manager account state
   ========================================================================= *)

(** Per-account state relevant to manager-operation validation and fee payment. *)
Record manager_account := {
  ma_counter : Z;   (** sequence number; next expected op counter is ma_counter + 1 *)
  ma_balance : Z;   (** spendable balance in mutez; must be non-negative *)
}.

(** Well-formed account: balance is non-negative. *)
Definition wf_account (acc : manager_account) : Prop :=
  0 <= acc.(ma_balance).

(* =========================================================================
   Block gas state
   ========================================================================= *)

(** Block-level gas budget. *)
Record block_gas := {
  bg_remaining : Z;   (** gas units remaining in the current block *)
}.

(** Well-formed gas state: remaining gas is non-negative. *)
Definition wf_gas (g : block_gas) : Prop :=
  0 <= g.(bg_remaining).

(* =========================================================================
   Manager operation data
   ========================================================================= *)

(** Fields of a manager operation relevant to fee-payment validation. *)
Record manager_op := {
  mo_src       : address;   (** source address — also used as conflict key *)
  mo_counter   : Z;         (** must equal ma_counter + 1 *)
  mo_fee       : Z;         (** announced fee in mutez; must satisfy 0 ≤ fee ≤ balance *)
  mo_gas_limit : Z;         (** announced gas limit; must satisfy 0 ≤ gas_limit ≤ bg_remaining *)
}.

(* =========================================================================
   Validation precondition
   ========================================================================= *)

(** [validate_manager_pre acc op gas]: the three checks that [validate.ml]
    performs for manager operations.  All three must hold before the source
    is inserted into [manager_seen] and the operation is accepted. *)
Definition validate_manager_pre
    (acc : manager_account)
    (op  : manager_op)
    (gas : block_gas) : Prop :=
  (* (1) Counter is the next expected value. *)
  op.(mo_counter)   = acc.(ma_counter) + 1 /\
  (* (2) Fee is non-negative and within the available balance. *)
  0 <= op.(mo_fee) /\
  op.(mo_fee)       <= acc.(ma_balance) /\
  (* (3) Gas limit is non-negative and within the block budget. *)
  0 <= op.(mo_gas_limit) /\
  op.(mo_gas_limit) <= gas.(bg_remaining).

(* =========================================================================
   Fee payment and gas consumption — total functions
   ========================================================================= *)

(** [apply_manager_fee acc op]: deduct the fee and increment the counter.
    This is a *total* function: it never fails.  The precondition ensures
    the results are well-formed (non-negative balance, correct counter). *)
Definition apply_manager_fee
    (acc : manager_account)
    (op  : manager_op)
    : manager_account :=
  {| ma_counter := acc.(ma_counter) + 1;
     ma_balance := acc.(ma_balance) - op.(mo_fee) |}.

(** [consume_gas gas op]: subtract the announced gas limit from the block budget.
    Also total; precondition guarantees non-negative result. *)
Definition consume_gas
    (gas : block_gas)
    (op  : manager_op)
    : block_gas :=
  {| bg_remaining := gas.(bg_remaining) - op.(mo_gas_limit) |}.

(* =========================================================================
   Main theorem — single operation
   ========================================================================= *)

(** If the three preconditions hold, then after fee payment and gas consumption:
    (a) the account balance is non-negative (baker can always collect the fee),
    (b) the counter is correctly incremented (replay protection maintained),
    (c) the block gas budget is non-negative (block gas invariant preserved). *)
Theorem validate_manager_fee_ok :
    forall (acc : manager_account) (op : manager_op) (gas : block_gas),
    wf_account acc ->
    wf_gas gas ->
    validate_manager_pre acc op gas ->
    let acc' := apply_manager_fee acc op in
    let gas' := consume_gas gas op in
    wf_account acc' /\
    acc'.(ma_counter) = acc.(ma_counter) + 1 /\
    wf_gas gas'.
Proof.
  intros acc op gas Hacc Hgas [Hctr [Hfee0 [Hfee [Hgas0 Hgas1]]]].
  unfold apply_manager_fee, consume_gas, wf_account, wf_gas.
  simpl. lia.
Qed.

(* =========================================================================
   Batch theorem — list of manager operations
   ========================================================================= *)

(** Apply fee payment to a list of manager operations, threading state. *)
Fixpoint apply_manager_fees
    (acc : manager_account)
    (gas : block_gas)
    (ops : list manager_op)
    : manager_account * block_gas :=
  match ops with
  | [] => (acc, gas)
  | op :: rest =>
      let acc' := apply_manager_fee acc op in
      let gas' := consume_gas gas op in
      apply_manager_fees acc' gas' rest
  end.

(** The sequential precondition for a list of manager operations.
    Each op is validated against the account/gas state produced by
    the preceding ops, with counters chaining: the k-th op has
    counter = initial_counter + k + 1. *)
Fixpoint validate_manager_list_pre
    (acc : manager_account)
    (gas : block_gas)
    (ops : list manager_op)
    : Prop :=
  match ops with
  | [] => True
  | op :: rest =>
      validate_manager_pre acc op gas /\
      let acc' := apply_manager_fee acc op in
      let gas' := consume_gas gas op in
      validate_manager_list_pre acc' gas' rest
  end.

(** If the sequential precondition holds for a list of manager operations,
    then after applying all fee payments:
    (a) the final account balance is non-negative, and
    (b) the final block gas budget is non-negative. *)
Theorem validate_manager_batch_fee_ok :
    forall (ops : list manager_op) (acc : manager_account) (gas : block_gas),
    wf_account acc ->
    wf_gas gas ->
    validate_manager_list_pre acc gas ops ->
    let (acc', gas') := apply_manager_fees acc gas ops in
    wf_account acc' /\ wf_gas gas'.
Proof.
  induction ops as [| op rest IH].
  - intros acc gas Hacc Hgas _. simpl. split; assumption.
  - intros acc gas Hacc Hgas [Hpre Hrest].
    simpl.
    destruct (validate_manager_fee_ok acc op gas Hacc Hgas Hpre)
      as [Hacc' [_ Hgas']].
    apply IH; assumption.
Qed.

(* =========================================================================
   Corollary — counter chaining
   ========================================================================= *)

(** After applying [n] fee payments starting from [acc], the counter has
    incremented by [n]. *)
Lemma apply_manager_fees_counter :
    forall (ops : list manager_op) (acc : manager_account) (gas : block_gas),
    (fst (apply_manager_fees acc gas ops)).(ma_counter) =
    acc.(ma_counter) + Z.of_nat (length ops).
Proof.
  induction ops as [| op rest IH].
  - intros acc gas. simpl. lia.
  - intros acc gas.
    simpl.
    rewrite IH.
    unfold apply_manager_fee. simpl.
    lia.
Qed.

(* =========================================================================
   Relationship to conflict model (ValidationTypes)
   ========================================================================= *)

(** A manager operation's conflict key is its source address.  A fully
    validated manager op (both conflict check and pre-condition) is
    represented as an [OpManager mo_src] in the conflict model.  The
    fee-payment theorem is orthogonal to the conflict check: they share
    only the source address. *)

(** If the conflict state does not already contain [op.mo_src] and the
    per-operation precondition holds, then [validate_op] succeeds and
    [apply_manager_fee] is well-formed. *)
Theorem validate_op_and_fee_ok :
    forall (cs : conflict_state) (cs' : conflict_state)
           (acc : manager_account) (op : manager_op) (gas : block_gas),
    validate_op cs (OpManager op.(mo_src)) = inr cs' ->
    wf_account acc ->
    wf_gas gas ->
    validate_manager_pre acc op gas ->
    let acc' := apply_manager_fee acc op in
    let gas' := consume_gas gas op in
    wf_account acc' /\ wf_gas gas' /\
    cs'.(manager_seen) = op.(mo_src) :: cs.(manager_seen).
Proof.
  intros cs cs' acc op gas Hconflict Hacc Hgas Hpre.
  destruct (validate_manager_fee_ok acc op gas Hacc Hgas Hpre) as [Hacc' [_ Hgas']].
  split; [exact Hacc' | split; [exact Hgas' |]].
  apply validate_op_manager_ok in Hconflict.
  exact (proj2 (proj2 (proj2 (proj2 Hconflict)))).
Qed.
