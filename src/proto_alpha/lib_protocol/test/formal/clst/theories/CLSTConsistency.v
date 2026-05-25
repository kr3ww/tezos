(** CLSTConsistency — Ground-term examples and Print Assumptions audit.

    13 examples verified by [reflexivity] or simple [exists] witnesses,
    covering all five transitions and the FA2.1 transfer.

    Print Assumptions confirms zero axioms for all core theorems.
*)

From Stdlib Require Import ZArith List Bool Lia.
Require Import CLSTSpec.CLSTTypes.
Require Import CLSTSpec.CLSTProofs.
Require Import CLSTSpec.CLSTFA2_1.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   Helper: a simple two-account state
   ========================================================================= *)

Definition s0 : clst_state :=
  {| cs_ledger := [(1, 1000); (2, 500)];
     cs_supply := 1500;
     cs_frozen := [];
     cs_finalizable := 0 |}.

Lemma wf_s0 : wf_state s0.
Proof.
  unfold wf_state, s0.
  refine (conj _ (conj _ (conj _ (conj _ (conj _ _))))).
  - (* NoDup [1; 2] *)
    apply NoDup_cons.
    + simpl. intros [H | []]; lia.
    + apply NoDup_cons; [simpl; tauto | constructor].
  - (* nonneg_ledger [(1,1000);(2,500)] *)
    intros k v Hin. simpl in Hin.
    destruct Hin as [[=<-<-] | [[=<-<-] | []]]; lia.
  - (* NoDup [] *) constructor.
  - (* nonneg_ledger [] *)
    intros k v Hin. simpl in Hin. contradiction.
  - (* 0 <= 0 *) simpl. lia.
  - (* ledger_sum = supply *) simpl. reflexivity.
Qed.

(* =========================================================================
   Deposit examples
   ========================================================================= *)

(** ex_deposit_ok: deposit 200 to addr=3 succeeds *)
Example ex_deposit_ok :
    do_deposit s0 3 200 =
    Some {| cs_ledger := [(3, 200); (1, 1000); (2, 500)];
            cs_supply := 1700;
            cs_frozen := [];
            cs_finalizable := 0 |}.
Proof. reflexivity. Qed.

(** ex_deposit_neg: negative amount fails *)
Example ex_deposit_neg :
    do_deposit s0 1 (-1) = None.
Proof. reflexivity. Qed.

(** ex_deposit_zero: zero amount to existing addr updates in place *)
Example ex_deposit_zero :
    do_deposit s0 1 0 =
    Some {| cs_ledger := [(1, 1000); (2, 500)];
            cs_supply := 1500;
            cs_frozen := [];
            cs_finalizable := 0 |}.
Proof. reflexivity. Qed.

(* =========================================================================
   Redeem examples
   ========================================================================= *)

(** ex_redeem_ok: redeem 300 from addr=1, cycle=5 *)
Example ex_redeem_ok :
    do_redeem s0 1 300 5 =
    Some {| cs_ledger := [(1, 700); (2, 500)];
            cs_supply := 1200;
            cs_frozen := [(5, 300)];
            cs_finalizable := 0 |}.
Proof. reflexivity. Qed.

(** ex_redeem_insufficient: balance too low fails *)
Example ex_redeem_insufficient :
    do_redeem s0 2 600 5 = None.
Proof. reflexivity. Qed.

(** ex_redeem_neg: negative amount fails *)
Example ex_redeem_neg :
    do_redeem s0 1 (-10) 5 = None.
Proof. reflexivity. Qed.

(* =========================================================================
   Transfer examples
   ========================================================================= *)

(** ex_transfer_ok: transfer 200 from addr=1 to addr=2 *)
Example ex_transfer_ok :
    do_transfer s0 1 2 200 =
    Some {| cs_ledger := [(2, 700); (1, 800)];
            cs_supply := 1500;
            cs_frozen := [];
            cs_finalizable := 0 |}.
Proof. reflexivity. Qed.

(** ex_transfer_insufficient: from_ has insufficient balance *)
Example ex_transfer_insufficient :
    do_transfer s0 2 1 600 = None.
Proof. reflexivity. Qed.

(** ex_transfer_self: self-transfer preserves net balance (decrement + increment cancel) *)
Example ex_transfer_self :
    do_transfer s0 1 1 200 =
    Some {| cs_ledger := [(1, 1000); (2, 500)];
            cs_supply := 1500;
            cs_frozen := [];
            cs_finalizable := 0 |}.
Proof. reflexivity. Qed.

(* =========================================================================
   Finalize examples
   ========================================================================= *)

Definition s_with_frozen : clst_state :=
  {| cs_ledger := [(1, 700)];
     cs_supply := 700;
     cs_frozen := [(5, 300)];
     cs_finalizable := 0 |}.

(** ex_finalize_ok: finalize cycle 5 *)
Example ex_finalize_ok :
    do_finalize s_with_frozen 5 =
    {| cs_ledger := [(1, 700)];
       cs_supply := 700;
       cs_frozen := [(5, 0)];
       cs_finalizable := 300 |}.
Proof. reflexivity. Qed.

(** ex_finalize_empty: finalize a cycle with no frozen (no-op) *)
Example ex_finalize_empty :
    do_finalize s_with_frozen 99 =
    {| cs_ledger := [(1, 700)];
       cs_supply := 700;
       cs_frozen := [(99, 0); (5, 300)];
       cs_finalizable := 0 |}.
Proof. reflexivity. Qed.

(* =========================================================================
   Slash examples (model only)
   ========================================================================= *)

(** ex_slash_ok: slash 200 from staking ledger *)
Example ex_slash_ok :
    do_slash {| ss_staking := 1500 |} 200 =
    Some {| ss_staking := 1300 |}.
Proof. reflexivity. Qed.

(** ex_slash_excess: cannot slash more than staking *)
Example ex_slash_excess :
    do_slash {| ss_staking := 100 |} 200 = None.
Proof. reflexivity. Qed.

(** ex_reward_ok: add reward to staking ledger *)
Example ex_reward_ok :
    do_reward {| ss_staking := 1000 |} 50 =
    Some {| ss_staking := 1050 |}.
Proof. reflexivity. Qed.

(* =========================================================================
   Inhabited witness
   ========================================================================= *)

(** The empty state is wf and has supply 0 — non-vacuous *)
Lemma spec_is_inhabited : wf_state empty_clst.
Proof. apply wf_empty_clst. Qed.

(* =========================================================================
   Print Assumptions audit
   ========================================================================= *)

Print Assumptions deposit_wf.
Print Assumptions redeem_wf.
Print Assumptions transfer_wf.
Print Assumptions finalize_wf.
Print Assumptions slash_wf.
Print Assumptions supply_conservation.
Print Assumptions fa2_transfer_supply_unchanged.
Print Assumptions fa2_transfer_sum_preserved.
Print Assumptions fa2_transfer_supply_conservation.
Print Assumptions balance_nonneg.
Print Assumptions supply_nonneg.
