(** ValidationConsistency — Ground-term sanity checks.

    Concrete [Compute] examples that exercise [validate_all] / [apply_all]
    on small, fully-specified inputs.  These complement the abstract proofs
    in [ValidationProofs] by showing the model produces expected values on
    explicit test vectors. *)

From Stdlib Require Import ZArith List Bool.
From ValidationSpec Require Import ValidationTypes ValidationSemantics ValidationProofs.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   Concrete test context
   ========================================================================= *)

(** Alice and Bob are two distinct addresses. *)
Definition alice : address := [1].
Definition bob   : address := [2].

(** A simple initial context:
      - alice has balance 100, counter 0
      - bob   has balance  50, counter 0
      - block gas remaining = 200 *)
Definition ctx0 : context := {|
  balance             := fun a =>
    if address_eqb a alice then 100
    else if address_eqb a bob then 50
    else 0;
  counter             := fun _ => 0;
  block_gas_remaining := 200;
|}.

(** Empty initial conflict state. *)
Definition cs0 : conflict_state := empty_conflict_state.

(* =========================================================================
   Example 1: empty list
   ========================================================================= *)

(** Validating the empty list succeeds and leaves context unchanged. *)
Example ex_empty :
  validate_all ctx0 cs0 [] = Some (cs0, ctx0).
Proof. reflexivity. Qed.

(** Applying the empty list succeeds and leaves context unchanged. *)
Example ex_empty_apply :
  apply_all [] ctx0 = Some ctx0.
Proof. reflexivity. Qed.

(* =========================================================================
   Example 2: single solvable manager operation
   ========================================================================= *)

(** Alice sends a manager op: counter=0, fee=10, gas=50. *)
Definition op_alice : operation :=
  Op_manager alice 0 10 50.

(** Validation succeeds. *)
Example ex_alice_valid :
  exists cs' ctx',
    validate_all ctx0 cs0 [op_alice] = Some (cs', ctx').
Proof.
  unfold op_alice. simpl.
  unfold validate_op, no_conflict, solvable, apply_op, stage1_apply.
  simpl. unfold address_eqb, empty_conflict_state. simpl.
  eexists. eexists. reflexivity.
Qed.

(** Application produces the expected context update. *)
Example ex_alice_apply :
  exists ctx',
    apply_all [op_alice] ctx0 = Some ctx' /\
    ctx'.(balance) alice = 90 /\
    ctx'.(counter) alice = 1  /\
    ctx'.(block_gas_remaining) = 150.
Proof.
  unfold op_alice.
  simpl. unfold apply_op, stage1_apply. simpl.
  unfold address_eqb. simpl.
  eexists. repeat split; reflexivity.
Qed.

(* =========================================================================
   Example 3: two distinct-source manager operations
   ========================================================================= *)

(** Bob sends a manager op: counter=0, fee=5, gas=30. *)
Definition op_bob : operation :=
  Op_manager bob 0 5 30.

(** Both operations validate and apply — sources are distinct (1M satisfied). *)
Example ex_two_managers :
  exists cs' ctx',
    validate_all ctx0 cs0 [op_alice; op_bob] = Some (cs', ctx').
Proof.
  unfold op_alice, op_bob. simpl.
  unfold validate_op, no_conflict, solvable, apply_op, stage1_apply.
  simpl. unfold address_eqb, empty_conflict_state. simpl.
  eexists. eexists. reflexivity.
Qed.

(** The final context reflects both deductions. *)
Example ex_two_managers_apply :
  exists ctx',
    apply_all [op_alice; op_bob] ctx0 = Some ctx' /\
    ctx'.(balance) alice = 90 /\
    ctx'.(balance) bob   = 45 /\
    ctx'.(block_gas_remaining) = 120.
Proof.
  unfold op_alice, op_bob.
  simpl. unfold apply_op, stage1_apply. simpl.
  unfold address_eqb. simpl.
  eexists. repeat split; reflexivity.
Qed.

(* =========================================================================
   Example 4: duplicate source fails validation (1M)
   ========================================================================= *)

(** A second alice operation is rejected after the first. *)
Definition op_alice2 : operation :=
  Op_manager alice 1 5 20.

Example ex_duplicate_source_fails :
  validate_all ctx0 cs0 [op_alice; op_alice2] = None.
Proof.
  unfold op_alice, op_alice2. simpl.
  unfold validate_op, no_conflict, solvable, apply_op, stage1_apply.
  simpl. unfold address_eqb, empty_conflict_state. simpl.
  reflexivity.
Qed.

(* =========================================================================
   Example 5: soundness theorem on a concrete instance
   ========================================================================= *)

(** Instantiate [validate_all_apply_all] on the two-manager example. *)
Example ex_soundness :
  forall cs' ctx',
    validate_all ctx0 cs0 [op_alice; op_bob] = Some (cs', ctx') ->
    apply_all [op_alice; op_bob] ctx0 = Some ctx'.
Proof.
  intros cs' ctx' Hval.
  eapply validate_all_apply_all. exact Hval.
Qed.
