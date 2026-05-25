(** CLSTFA2_1 — FA2.1 balance conservation properties.

    The FA2.1 standard (TZIP-26) specifies that:
    1. transfer does not change total_supply.
    2. The from_ balance decreases by amount.
    3. The to_ balance increases by amount.
    4. The sum of all balances is preserved.

    This theory formalises these four properties for the CLST implementation
    and proves zero-balance floor (non-negativity of individual balances).
*)

From Stdlib Require Import ZArith List Bool Lia.
Require Import CLSTSpec.CLSTTypes.
Require Import CLSTSpec.CLSTProofs.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   FA2.1 properties
   ========================================================================= *)

(** FA2.1-P1: transfer does not change total_supply. *)
Theorem fa2_transfer_supply_unchanged : forall s from_ to_ amount s',
    do_transfer s from_ to_ amount = Some s' ->
    s'.(cs_supply) = s.(cs_supply).
Proof.
  intros s from_ to_ amount s' H. exact (transfer_supply s from_ to_ amount s' H).
Qed.

(** FA2.1-P2: from_ balance decreases by amount on transfer (requires from_ <> to_). *)
Theorem fa2_transfer_from_decreases : forall s from_ to_ amount s',
    wf_state s ->
    from_ <> to_ ->
    do_transfer s from_ to_ amount = Some s' ->
    ledger_get s'.(cs_ledger) from_ = ledger_get s.(cs_ledger) from_ - amount.
Proof.
  intros s from_ to_ amount s' Hwf Hne H.
  exact (transfer_from_balance s from_ to_ amount s' Hwf Hne H).
Qed.

(** FA2.1-P3: to_ balance increases by amount on transfer (when from_ <> to_). *)
Theorem fa2_transfer_to_increases : forall s from_ to_ amount s',
    wf_state s ->
    from_ <> to_ ->
    do_transfer s from_ to_ amount = Some s' ->
    ledger_get s'.(cs_ledger) to_ = ledger_get s.(cs_ledger) to_ + amount.
Proof.
  intros s from_ to_ amount s' Hwf Hne H.
  exact (transfer_to_balance s from_ to_ amount s' Hwf Hne H).
Qed.

(** FA2.1-P4: sum of all balances preserved by transfer. *)
Theorem fa2_transfer_sum_preserved : forall s from_ to_ amount s',
    wf_state s ->
    do_transfer s from_ to_ amount = Some s' ->
    ledger_sum s'.(cs_ledger) = ledger_sum s.(cs_ledger).
Proof.
  intros s from_ to_ amount s' Hwf H.
  exact (transfer_sum_preserved s from_ to_ amount s' Hwf H).
Qed.

(** FA2.1-P5: after transfer, supply conservation is preserved. *)
Theorem fa2_transfer_supply_conservation : forall s from_ to_ amount s',
    wf_state s ->
    do_transfer s from_ to_ amount = Some s' ->
    ledger_sum s'.(cs_ledger) = s'.(cs_supply).
Proof.
  intros s from_ to_ amount s' Hwf H.
  assert (Hwf' : wf_state s') by (apply transfer_wf with (s := s) (from_ := from_) (to_ := to_) (amount := amount); assumption).
  apply supply_conservation. exact Hwf'.
Qed.

(** FA2.1-P6: from_ balance remains non-negative after transfer
    (enforced by the balance check in do_transfer; requires from_ <> to_). *)
Theorem fa2_transfer_from_nonneg : forall s from_ to_ amount s',
    wf_state s ->
    from_ <> to_ ->
    do_transfer s from_ to_ amount = Some s' ->
    0 <= ledger_get s'.(cs_ledger) from_.
Proof.
  intros s from_ to_ amount s' Hwf Hne H.
  rewrite (transfer_from_balance _ _ _ _ _ Hwf Hne H).
  unfold do_transfer in H.
  destruct (amount <? 0); [discriminate|].
  destruct (ledger_get s.(cs_ledger) from_ <? amount) eqn:Hlt; [discriminate|].
  apply Z.ltb_ge in Hlt. lia.
Qed.

(** FA2.1-P7: deposit preserves supply conservation. *)
Theorem fa2_deposit_supply_conservation : forall s addr amount s',
    wf_state s ->
    0 <= amount ->
    do_deposit s addr amount = Some s' ->
    ledger_sum s'.(cs_ledger) = s'.(cs_supply).
Proof.
  intros s addr amount s' Hwf Hamt H.
  assert (Hwf' : wf_state s') by (apply deposit_wf with (s := s) (addr := addr) (amount := amount); assumption).
  apply supply_conservation. exact Hwf'.
Qed.

(** FA2.1-P8: redeem preserves supply conservation. *)
Theorem fa2_redeem_supply_conservation : forall s addr amount cycle s',
    wf_state s ->
    do_redeem s addr amount cycle = Some s' ->
    ledger_sum s'.(cs_ledger) = s'.(cs_supply).
Proof.
  intros s addr amount cycle s' Hwf H.
  assert (Hwf' : wf_state s') by (apply redeem_wf with (s := s) (addr := addr) (amount := amount) (cycle := cycle); assumption).
  apply supply_conservation. exact Hwf'.
Qed.

(* =========================================================================
   Zero-supply floor
   ========================================================================= *)

(** The total supply is always non-negative (from wf_state). *)
Theorem supply_nonneg : forall s,
    wf_state s ->
    0 <= s.(cs_supply).
Proof.
  intros s Hwf.
  rewrite <- (supply_conservation s Hwf).
  apply ledger_sum_nonneg.
  destruct Hwf as [_ [Hnn _]]. exact Hnn.
Qed.

(** Individual balances are always non-negative (from wf_state). *)
Theorem balance_nonneg : forall s addr,
    wf_state s ->
    0 <= ledger_get s.(cs_ledger) addr.
Proof.
  intros s addr [_ [Hnn _]].
  apply ledger_get_nonneg. exact Hnn.
Qed.

(** Frozen amounts are always non-negative (from wf_state). *)
Theorem frozen_nonneg : forall s cycle,
    wf_state s ->
    0 <= ledger_get s.(cs_frozen) cycle.
Proof.
  intros s cycle [_ [_ [_ [Hfnn _]]]].
  apply ledger_get_nonneg. exact Hfnn.
Qed.
