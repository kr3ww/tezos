(** ValidationSemantics — Computable functions mirroring the validation and
    application pipeline of [validate.ml] and [apply.ml].

    All functions are total and return [option] to signal failure. *)

From Stdlib Require Import ZArith List Bool Permutation.
From ValidationSpec Require Import ValidationTypes.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   Solvability predicate (manager operations)
   ========================================================================= *)

(** A manager operation is solvable in [ctx] when:
      1. [ctr] equals the next expected counter for [src] in [ctx];
      2. [fee] does not exceed [src]'s spendable balance;
      3. [gas_limit] is strictly positive;
      4. [gas_limit] does not exceed the remaining block gas.

    This mirrors [validate.ml]'s [check_consistency] +
    [check_sanity_and_find_public_key] solvability checks. *)
Definition solvable (ctx : context) (src : address)
    (ctr fee gas : Z) : bool :=
  Z.eqb  ctr  (ctx.(counter) src)        &&
  Z.leb  fee  (ctx.(balance) src)        &&
  Z.ltb  Z.zero gas                      &&
  Z.leb  gas  (ctx.(block_gas_remaining)).

(* =========================================================================
   Conflict check
   ========================================================================= *)

(** [no_conflict cs op] is [true] when [op] does not conflict with any
    operation already recorded in [cs].

    Mirrors [validate.ml]'s [check_*_operation_conflict] functions. *)
Definition no_conflict (cs : conflict_state) (op : operation) : bool :=
  match op with
  | Op_manager src _ _ _    => negb (cs.(manager_seen) src)
  | Op_consensus slot lvl r => negb (cs.(consensus_seen) slot lvl r)
  | Op_voting src           => negb (cs.(voting_seen) src)
  | Op_anonymous h          => negb (cs.(anonymous_seen) h)
  | Op_noop                 => true
  end.

(* =========================================================================
   Conflict-state update
   ========================================================================= *)

(** Record that [op] has been validated by updating the appropriate map in
    [cs].  Mirrors [validate.ml]'s [add_valid_operation]. *)
Definition record_op (cs : conflict_state) (op : operation) : conflict_state :=
  match op with
  | Op_manager src _ _ _ =>
      {| manager_seen   := fun a     => address_eqb a src || cs.(manager_seen) a;
         consensus_seen := cs.(consensus_seen);
         voting_seen    := cs.(voting_seen);
         anonymous_seen := cs.(anonymous_seen) |}
  | Op_consensus slot lvl r =>
      {| manager_seen   := cs.(manager_seen);
         consensus_seen := fun s l rr =>
           (Nat.eqb s slot && Z.eqb l lvl && Z.eqb rr r)
           || cs.(consensus_seen) s l rr;
         voting_seen    := cs.(voting_seen);
         anonymous_seen := cs.(anonymous_seen) |}
  | Op_voting src =>
      {| manager_seen   := cs.(manager_seen);
         consensus_seen := cs.(consensus_seen);
         voting_seen    := fun a => address_eqb a src || cs.(voting_seen) a;
         anonymous_seen := cs.(anonymous_seen) |}
  | Op_anonymous h =>
      {| manager_seen   := cs.(manager_seen);
         consensus_seen := cs.(consensus_seen);
         voting_seen    := cs.(voting_seen);
         anonymous_seen := fun h' =>
           match list_eq_dec Z.eq_dec h' h with
           | left _  => true
           | right _ => cs.(anonymous_seen) h'
           end |}
  | Op_noop =>
      cs
  end.

(* =========================================================================
   Single-operation validation
   ========================================================================= *)

(** Validate one operation against [ctx] and current conflict state [cs].
    Returns the updated conflict state on success, [None] on conflict or
    solvability failure.

    For non-manager operations only the conflict check is performed (their
    full validity is guaranteed by the protocol's block-level checks).
    For manager operations the solvability check is additionally required. *)
Definition validate_op (ctx : context) (cs : conflict_state)
    (op : operation) : option conflict_state :=
  if no_conflict cs op then
    match op with
    | Op_manager src ctr fee gas =>
        if solvable ctx src ctr fee gas
        then Some (record_op cs op)
        else None
    | _ =>
        Some (record_op cs op)
    end
  else None.

(* =========================================================================
   Stage-1 context update (manager operations)
   ========================================================================= *)

(** Apply the mandatory first stage of manager operation application:
      - deduct [fee] from [src]'s balance;
      - increment [src]'s counter;
      - deduct [gas] from the block's remaining gas budget.

    Returns [None] only if the balance or gas budget is insufficient —
    which [solvable] prevents from occurring for validated operations. *)
Definition stage1_apply (ctx : context) (src : address)
    (fee gas : Z) : option context :=
  let new_bal := ctx.(balance) src - fee in
  let new_gas := ctx.(block_gas_remaining) - gas in
  if Z.ltb new_bal Z.zero || Z.ltb new_gas Z.zero then None
  else
    Some {|
      balance := fun a =>
        if address_eqb a src then new_bal else ctx.(balance) a;
      counter := fun a =>
        if address_eqb a src
        then ctx.(counter) src + 1
        else ctx.(counter) a;
      block_gas_remaining := new_gas;
    |}.

(* =========================================================================
   Single-operation application
   ========================================================================= *)

(** Apply one operation to [ctx].

    For manager operations this is stage 1 (fee + counter + gas).  Stage 2
    (the operation's semantic effects) is modelled as a context-preserving
    no-op: if stage 2 fails the context reverts to the stage-1 result, which
    matches [apply.mli]'s contract ("the function returns the context obtained
    at the end of the first stage").

    For non-manager operations, [apply.mli] guarantees that a validated
    operation always fully succeeds, so we model apply as the identity
    (no context change needed for the conservation proof). *)
Definition apply_op (ctx : context) (op : operation) : option context :=
  match op with
  | Op_manager src _ fee gas => stage1_apply ctx src fee gas
  | _                        => Some ctx
  end.

(* =========================================================================
   Batch validation
   ========================================================================= *)

(** Validate a list of operations left-to-right, threading both the conflict
    state and the context (updating it via [apply_op] after each validated
    operation, just as [apply_all] will do).

    This is essential for soundness: gas is consumed as each manager operation
    is validated, so the solvability check for later operations sees the
    remaining gas budget.

    Returns [(cs', ctx')] where [ctx'] equals the context that [apply_all]
    would produce; returns [None] as soon as any operation fails validation. *)
Fixpoint validate_all (ctx : context) (cs : conflict_state)
    (ops : list operation) : option (conflict_state * context) :=
  match ops with
  | []        => Some (cs, ctx)
  | op :: rest =>
      match validate_op ctx cs op with
      | None     => None
      | Some cs' =>
          match apply_op ctx op with
          | None      => None   (* unreachable when validate_op succeeds *)
          | Some ctx' => validate_all ctx' cs' rest
          end
      end
  end.

(* =========================================================================
   Sequential application of a list
   ========================================================================= *)

(** Apply operations left-to-right, threading the context.
    Returns [None] if any individual [apply_op] fails. *)
Fixpoint apply_all (ops : list operation) (ctx : context) : option context :=
  match ops with
  | []        => Some ctx
  | op :: rest =>
      match apply_op ctx op with
      | None      => None
      | Some ctx' => apply_all rest ctx'
      end
  end.

(* =========================================================================
   Pass ordering
   ========================================================================= *)

(** A list of operations is pass-ordered when passes are non-decreasing. *)
Fixpoint is_pass_ordered (ops : list operation) : bool :=
  match ops with
  | []  | [_] => true
  | op1 :: (op2 :: _) as rest =>
      pass_le (pass_of op1) (pass_of op2) && is_pass_ordered rest
  end.
