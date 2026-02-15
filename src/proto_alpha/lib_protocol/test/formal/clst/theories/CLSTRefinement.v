(** CLSTRefinement — Refinement bridge between contract-level and
    white-paper-level specifications.

    Proves that the contract-level spec (Level 1, CLSTContract) is a
    correct specialization of the white-paper spec (Level 2, Celestez)
    when the exchange rate R = 1.

    The key insight: when R = L/S = 1, we have L = S, and:
    - deposit of Δ tez mints Δ/R = Δ tokens (same as 1:1)
    - redeem of u tokens burns u*R = u tez (same as 1:1) *)

From Stdlib Require Import QArith ZArith Lia.
From CLSTSpec Require Import CLSTTypes CLSTContract.
From CLSTSpec Require Import Celestez.

Import Celestez.

Open Scope Q_scope.

(** ========== Relation between protocol state and contract state ========== *)

(** [relates σ st] connects a white-paper state [σ] with a contract
    storage [st]. When R=1, L=S=total_supply. *)
Definition relates (σ : state) (st : storage) : Prop :=
  σ.(L) == inject_Z (st_total_supply st)
  /\ σ.(S) == inject_Z (st_total_supply st).

(** ========== Deposit refinement ========== *)

(** When R=1, a Celestez deposit of Δ produces the same total_supply
    change as a contract-level deposit. *)

Theorem deposit_refinement :
  forall σ (Δ_z : Z) st sender,
    let Δ := inject_Z Δ_z in
    R_rate σ == 1 ->
    relates σ st ->
    (Δ_z > 0)%Z ->
    exists st',
      execute_deposit sender Δ_z st = inl st'
      /\ relates (deposit σ {| dep_amount := Δ |}) st'.
Proof.
  intros σ Δ_z st sender Δ HR1 Hrel HΔpos.
  unfold relates in Hrel. destruct Hrel as [HL HS].
  unfold execute_deposit.
  assert (HΔ_leb : (Δ_z <=? 0)%Z = false).
  { apply Z.leb_gt. lia. }
  rewrite HΔ_leb.
  eexists. split; [reflexivity|].
  unfold relates, deposit. simpl.
  split.
  - (* L' = L + Δ = total_supply + Δ_z *)
    rewrite HL. rewrite inject_Z_plus. reflexivity.
  - (* S' = S + Δ/R = S + Δ (since R=1, Δ/1 = Δ) *)
    rewrite HS.
    assert (Hunit : Δ / R_rate σ == Δ).
    { rewrite HR1. unfold Qdiv. rewrite Qmult_1_r. reflexivity. }
    rewrite Hunit.
    subst Δ. rewrite inject_Z_plus. reflexivity.
Qed.

(** ========== Redeem refinement ========== *)

(** When R=1, a Celestez redeem of u tokens removes u from both L and S,
    matching the contract-level redeem. *)

Theorem redeem_refinement :
  forall σ (u_z : Z) st sender b,
    let u := inject_Z u_z in
    R_rate σ == 1 ->
    relates σ st ->
    (u_z > 0)%Z ->
    (u_z <= st_total_supply st)%Z ->
    (u_z <= int64_max)%Z ->
    (u_z <= get_balance sender (st_ledger st))%Z ->
    exists st',
      execute_redeem sender u_z 0%Z st = inl st'
      /\ let σ' := redeem σ {| redeem_units := u; redeem_block := b |} in
         σ'.(L) == inject_Z (st_total_supply st')
         /\ σ'.(S) == inject_Z (st_total_supply st').
Proof.
  intros σ u_z st sender b u HR1 Hrel Hupos Husup Humax Hubal.
  unfold relates in Hrel. destruct Hrel as [HL HS].
  unfold execute_redeem.
  (* attached_tez = 0, so negb (0 =? 0) = false *)
  simpl.
  (* u_z > 0, so u_z <=? 0 = false *)
  assert (H_leb : (u_z <=? 0)%Z = false) by (apply Z.leb_gt; lia).
  rewrite H_leb.
  (* u_z <= int64_max, so u_z >? int64_max = false *)
  assert (H_gtb : (u_z >? int64_max)%Z = false).
  { unfold Z.gtb. destruct (u_z ?= int64_max)%Z eqn:Hcmp; auto.
    exfalso. apply Z.compare_gt_iff in Hcmp. lia. }
  rewrite H_gtb.
  (* get_balance sender >= u_z, so get_balance <? u_z = false *)
  assert (H_ltb : (get_balance sender (st_ledger st) <? u_z)%Z = false)
    by (apply Z.ltb_ge; lia).
  rewrite H_ltb.
  eexists. split; [reflexivity|].
  unfold redeem. simpl. subst u.
  (* Goal: L σ - inject_Z u_z * R_rate σ == inject_Z (total_supply - u_z)
     and  S σ - inject_Z u_z == inject_Z (total_supply - u_z) *)
  assert (Hunit : inject_Z u_z * R_rate σ == inject_Z u_z).
  { rewrite HR1. ring. }
  replace (st_total_supply st - u_z)%Z with (st_total_supply st + (- u_z))%Z by lia.
  rewrite inject_Z_plus. rewrite inject_Z_opp.
  split.
  - rewrite Hunit. rewrite HL. ring.
  - rewrite HS. ring.
Qed.

(** ========== R=1 initial state ========== *)

(** The empty contract state relates to a protocol state where L=S=0. *)

Lemma relates_initial :
  forall σ,
    σ.(L) == 0 ->
    σ.(S) == 0 ->
    relates σ (mkStorage (AddrMap.empty amount) 0%Z).
Proof.
  intros σ HL HS.
  unfold relates. simpl.
  split; assumption.
Qed.
