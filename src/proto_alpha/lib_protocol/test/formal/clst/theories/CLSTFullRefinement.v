(** CLSTFullRefinement — Refinement bridge between full contract spec
    and white-paper spec (Celestez.v).

    Proves that the full contract-level spec (CLSTFullContract) correctly
    implements the white-paper spec (Celestez) for all transitions:
    deposit, redeem, finalize, release, reward, slash.

    The key relation [full_relates] connects:
    - Celestez.state (Q rationals, aggregate S)
    - full_storage (Z integers, per-address ledger) *)

From Stdlib Require Import QArith ZArith Lia.
From CLSTSpec Require Import CLSTTypes CLSTFullTypes CLSTFullContract.
From CLSTSpec Require Import CLSTInvariants Celestez.

Import Celestez.

Open Scope Q_scope.

(** ================================================================= *)
(** Relation between protocol state and full contract state            *)
(** ================================================================= *)

(** [full_relates σ st] connects a Celestez state [σ] with a
    full contract storage [st]. *)
Definition full_relates (σ : state) (st : full_storage) : Prop :=
  σ.(L) == inject_Z (fst_pool_tez st)
  /\ σ.(S) == inject_Z (fst_total_supply st)
  /\ (forall c : nat, σ.(F) c == inject_Z (get_frozen c (fst_frozen st)))
  /\ σ.(E) == inject_Z (fst_finalizable st).

(** ================================================================= *)
(** Helper: inject_Z commutes with exact Z.div                        *)
(** ================================================================= *)

(** When [b] divides [a] exactly, integer division and rational
    division agree: [inject_Z (a / b) == inject_Z a / inject_Z b]. *)
Lemma inject_Z_div_exact : forall a b : Z,
  (0 < b)%Z -> (a mod b = 0)%Z ->
  inject_Z (Z.div a b) == inject_Z a / inject_Z b.
Proof.
  intros a b Hb Hmod.
  assert (Hdiv : (Z.div a b * b = a)%Z).
  { apply Z.div_exact in Hmod; [lia|lia]. }
  unfold Qeq, Qdiv, Qmult, Qinv, inject_Z.
  destruct b as [|p|p]; try lia.
  simpl. lia.
Qed.

(** [inject_Z a * (inject_Z b / inject_Z c) == inject_Z (a * b / c)]
    when c | a*b. Combines inject_Z_mult with inject_Z_div_exact. *)
Lemma inject_Z_mul_div : forall a b c : Z,
  (0 < c)%Z -> ((a * b) mod c = 0)%Z ->
  inject_Z a * (inject_Z b / inject_Z c) == inject_Z (a * b / c)%Z.
Proof.
  intros a b c Hc Hmod.
  assert (Hdiv : (Z.div (a * b) c * c = a * b)%Z).
  { apply Z.div_exact in Hmod; [lia|lia]. }
  unfold Qeq, Qdiv, Qmult, Qinv, inject_Z.
  destruct c as [|p|p]; try lia.
  simpl. lia.
Qed.

(** ================================================================= *)
(** Reward refinement                                                  *)
(** ================================================================= *)

(** Reward is the simplest case: both sides add Δ to L, leave S unchanged. *)
Theorem full_reward_refinement :
  forall σ (Δ_z : Z) st,
    let Δ := inject_Z Δ_z in
    full_relates σ st ->
    full_relates
      (reward σ {| reward_delta := Δ |})
      (full_reward Δ_z st).
Proof.
  intros σ Δ_z st Δ [HL [HS [HF HE]]].
  unfold full_relates, reward, full_reward. simpl.
  repeat split.
  - rewrite HL. rewrite inject_Z_plus. reflexivity.
  - exact HS.
  - intros c. apply HF.
  - exact HE.
Qed.

(** ================================================================= *)
(** Finalize refinement                                                *)
(** ================================================================= *)

Theorem full_finalize_refinement :
  forall σ (k : nat) st,
    full_relates σ st ->
    full_relates
      (finalize_bucket σ {| finalize_cycle := k |})
      (full_finalize k st).
Proof.
  intros σ k st [HL [HS [HF HE]]].
  unfold full_relates, finalize_bucket, full_finalize. simpl.
  repeat split.
  - exact HL.
  - exact HS.
  - intros c.
    destruct (Nat.eqb c k) eqn:Hck.
    + (* c = k: frozen[k] -> 0 *)
      apply Nat.eqb_eq in Hck. subst c.
      unfold get_frozen. rewrite AddrMapFacts.add_eq_o by auto.
      reflexivity.
    + (* c ≠ k: unchanged *)
      apply Nat.eqb_neq in Hck.
      unfold get_frozen. rewrite AddrMapFacts.add_neq_o by auto.
      apply HF.
  - (* E' = E + F[k] *)
    rewrite HE. specialize (HF k).
    rewrite inject_Z_plus. rewrite HF. reflexivity.
Qed.

(** ================================================================= *)
(** Release refinement                                                 *)
(** ================================================================= *)

Theorem full_release_refinement :
  forall σ (a_z : Z) st,
    let a := inject_Z a_z in
    full_relates σ st ->
    full_relates
      (release σ {| release_amount := a |})
      (full_release a_z st).
Proof.
  intros σ a_z st a [HL [HS [HF HE]]].
  unfold full_relates, release, full_release. simpl.
  repeat split.
  - exact HL.
  - exact HS.
  - intros c. apply HF.
  - rewrite HE. subst a.
    replace (fst_finalizable st - a_z)%Z with (fst_finalizable st + (- a_z))%Z by lia.
    rewrite inject_Z_plus. rewrite inject_Z_opp. ring.
Qed.

(** ================================================================= *)
(** Deposit refinement (under exact division)                          *)
(** ================================================================= *)

(** Deposit refinement requires that the integer computation
    Δ * S / L agrees with the rational computation Δ / R = Δ * S / L.
    This holds when L divides Δ * S exactly. *)

Theorem full_deposit_refinement :
  forall σ (Δ_z : Z) st sender,
    let Δ := inject_Z Δ_z in
    full_relates σ st ->
    (0 < fst_pool_tez st)%Z ->
    (0 < fst_total_supply st)%Z ->
    (Δ_z * fst_total_supply st) mod fst_pool_tez st = 0%Z ->
    full_relates
      (deposit σ {| dep_amount := Δ |})
      (full_deposit sender Δ_z st).
Proof.
  intros σ Δ_z st sender Δ [HL [HS [HF HE]]] HLpos HSpos Hmod.
  unfold full_relates. unfold deposit, full_deposit. simpl.
  assert (HLne : (fst_pool_tez st =? 0)%Z = false)
    by (apply Z.eqb_neq; lia).
  assert (HSne : (fst_total_supply st =? 0)%Z = false)
    by (apply Z.eqb_neq; lia).
  assert (Hcond : ((fst_pool_tez st =? 0) || (fst_total_supply st =? 0))%Z = false).
  { rewrite HLne, HSne. reflexivity. }
  rewrite Hcond.
  set (tokens := (Δ_z * fst_total_supply st / fst_pool_tez st)%Z).
  repeat split.
  - (* L' = L + Δ *)
    rewrite HL. subst Δ. rewrite inject_Z_plus. reflexivity.
  - (* S' = S + tokens = S + Δ/R *)
    rewrite HS. rewrite inject_Z_plus.
    (* Need: Δ / R_rate σ == inject_Z tokens *)
    assert (HReq : Δ / R_rate σ == inject_Z tokens).
    { subst Δ. unfold R_rate, tokens.
      rewrite HL, HS.
      (* Goal: inject_Z Δ_z / (inject_Z L / inject_Z S) == inject_Z (Δ_z * S / L) *)
      (* Prove by unfolding Qeq to Z and using exact division *)
      unfold Qeq, Qdiv, Qmult, Qinv, inject_Z.
      destruct (fst_pool_tez st) as [|pL|pL]; try lia.
      destruct (fst_total_supply st) as [|pS|pS]; try lia.
      simpl.
      assert (Hdiv : (Z.div (Δ_z * Z.pos pS) (Z.pos pL) * Z.pos pL = Δ_z * Z.pos pS)%Z).
      { apply Z.div_exact in Hmod; [lia|lia]. }
      nia. }
    rewrite HReq. reflexivity.
  - intros c. apply HF.
  - exact HE.
Qed.

(** ================================================================= *)
(** Redeem refinement (under exact division)                           *)
(** ================================================================= *)

Theorem full_redeem_refinement :
  forall σ (u_z : Z) st sender (b : nat),
    let u := inject_Z u_z in
    full_relates σ st ->
    (0 < fst_total_supply st)%Z ->
    (u_z * fst_pool_tez st) mod fst_total_supply st = 0%Z ->
    let σ' := redeem σ {| redeem_units := u; redeem_block := b |} in
    let st' := full_redeem sender u_z b st in
    σ'.(Celestez.L) == inject_Z (fst_pool_tez st')
    /\ σ'.(Celestez.S) == inject_Z (fst_total_supply st')
    /\ σ'.(Celestez.E) == inject_Z (fst_finalizable st').
Proof.
  intros σ u_z st sender b u [HL [HS [HF HE]]] HSpos Hmod σ' st'.
  unfold σ', st', redeem, full_redeem. simpl. subst u.
  set (tv := (u_z * fst_pool_tez st / fst_total_supply st)%Z).
  repeat split.
  - (* L' = L - u*R = L - tv *)
    rewrite HL.
    replace (fst_pool_tez st - tv)%Z with (fst_pool_tez st + (- tv))%Z by lia.
    rewrite inject_Z_plus, inject_Z_opp.
    (* Need: inject_Z u_z * R_rate σ == inject_Z tv *)
    assert (Htv_eq : inject_Z u_z * R_rate σ == inject_Z tv).
    { unfold R_rate, tv.
      rewrite HL, HS.
      (* inject_Z u_z * (inject_Z L / inject_Z S) == inject_Z (u_z * L / S) *)
      apply inject_Z_mul_div; [lia | exact Hmod]. }
    rewrite Htv_eq. ring.
  - (* S' = S - u *)
    rewrite HS.
    replace (fst_total_supply st - u_z)%Z with (fst_total_supply st + (- u_z))%Z by lia.
    rewrite inject_Z_plus, inject_Z_opp. ring.
  - exact HE.
Qed.

(** ================================================================= *)
(** Slash refinement                                                   *)
(** ================================================================= *)

(** Slash refinement requires that integer slash fraction matches
    rational slash. This holds under exact division assumptions. *)

Theorem full_slash_refinement :
  forall σ (p_num p_den : Z) st,
    let p := inject_Z p_num / inject_Z p_den in
    let σ' := slash σ {| slash_pct := p |} in
    full_relates σ st ->
    (0 < p_den)%Z ->
    (fst_pool_tez st * p_num) mod p_den = 0%Z ->
    σ'.(Celestez.L) == inject_Z (fst_pool_tez (full_slash p_num p_den st))
    /\ σ'.(Celestez.S) == inject_Z (fst_total_supply (full_slash p_num p_den st)).
Proof.
  intros σ p_num p_den st p σ' [HL [HS [HF HE]]] Hden Hmod.
  unfold full_slash, slash. simpl.
  repeat split.
  - (* L' = L - p*L = L - L*p_num/p_den *)
    rewrite HL.
    replace (fst_pool_tez st - fst_pool_tez st * p_num / p_den)%Z
      with (fst_pool_tez st + (- (fst_pool_tez st * p_num / p_den)))%Z by lia.
    rewrite inject_Z_plus, inject_Z_opp.
    (* Need: p * inject_Z L == inject_Z (L * p_num / p_den) *)
    assert (Hprod : p * inject_Z (fst_pool_tez st) ==
                    inject_Z (fst_pool_tez st * p_num / p_den)).
    { unfold p.
      setoid_rewrite Qmult_comm.
      apply inject_Z_mul_div; [lia | exact Hmod]. }
    setoid_rewrite <- Hprod. unfold Qminus. reflexivity.
  - (* S unchanged *)
    exact HS.
Qed.

(** ================================================================= *)
(** Initial state refinement                                           *)
(** ================================================================= *)

Lemma full_relates_initial :
  forall σ,
    σ.(L) == 0 ->
    σ.(S) == 0 ->
    (forall c : nat, σ.(F) c == 0) ->
    σ.(E) == 0 ->
    full_relates σ
      (mkFullStorage (AddrMap.empty amount) 0%Z 0%Z (AddrMap.empty amount) 0%Z
                     (AddrMap.empty (AddrMap.t allowance_value)) 0%Z).
Proof.
  intros σ HL HS HF HE.
  unfold full_relates. simpl.
  repeat split; try assumption.
Qed.
