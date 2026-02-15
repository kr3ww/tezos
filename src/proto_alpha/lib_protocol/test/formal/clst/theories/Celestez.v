(** Celestez – Rocq specification of Section 2 with explicit invariants
    and lemmas.

    - tez modeled as Q (rationals)
    - explicit invariants:
        * exchange_rate_def
        * ledger_decomposition
        * state_wf
    - small-step relation:
        step : block_event -> state -> state -> Prop
    - lemmas for deposit, reward, redeem, slash
 *)

From Stdlib Require Import QArith List.
Import ListNotations.

Module Celestez.

(* === Concrete numeric model for tez ====================================== *)

Definition tez := Q.
Local Open Scope Q_scope.

(* Non-negative tez *)
Definition tez_nonneg (x : tez) : Prop := (0 <= x)%Q.

Lemma tez_add_nonneg :
  forall x y, 0 <= x -> 0 <= y -> 0 <= x + y.
Proof.
  intros x y Hx Hy.
  (* Use Qplus_le_compat: if 0 <= x and 0 <= y then 0+0 <= x+y *)
  assert (H : (0 + 0 <= x + y)%Q).
  { apply Qplus_le_compat; assumption. }
  (* 0 + 0 is just 0 *)
  now rewrite Qplus_0_l in H.
Qed.

Lemma tez_sub_nonneg :
  forall x y, 0 <= x -> y <= x -> 0 <= x - y.
Proof.
   intros x y Hx Hylex.
  unfold Qminus.
  (* Qle_minus_iff y x : y <= x <-> 0 <= x + -y *)
  apply (proj1 (Qle_minus_iff y x)).
  exact Hylex. 
Qed.

Lemma tez_mul_nonneg :
  forall x y, 0 <= x -> 0 <= y -> 0 <= x * y.
Proof.
  intros x y Hx Hy.
  apply Qmult_le_0_compat; assumption.
Qed.

Lemma tez_scale_le :
  forall p x,
    0 <= p <= 1 ->
    tez_nonneg x ->
    (p * x <= x)%Q.
Proof.
  intros p x [Hp0 Hp1] Hx.
  unfold tez_nonneg in Hx.
  (* Use Qmult_le_compat_r : if a <= b and 0 <= z then a*z <= b*z *)
  assert (H : (p * x <= 1 * x)%Q).
  { apply Qmult_le_compat_r; [exact Hp1 | exact Hx]. }
  (* 1 * x = x *)
  now rewrite Qmult_1_l in H.
Qed.


(* === Basic identifiers =================================================== *)

Definition validator_id := nat.
Definition cycle        := nat.
Definition block        := nat.

(* Simplified cycle structure: fixed cycle length. *)
Parameter cycle_length : nat.
Axiom cycle_length_pos : (cycle_length > 0)%nat.

Definition cycle_of (b : block) : cycle :=
  Nat.div b  cycle_length.

(* === System state ======================================================== *)

Record state := {
  L : tez;                      (* system-level staking ledger L_t *)
  S : tez;                      (* token supply S_t *)
  V : list validator_id;        (* validator registry V_t *)
  fee : validator_id -> Q;      (* f(v) *)
  cap : validator_id -> tez;    (* cap(v) >= 0 *)
  F : cycle -> tez;             (* Frozen ledger F_t *)
  E : tez                       (* Finalizable ledger E_t *)
}.

(* Non-negativity invariant on numeric fields *)
Definition state_wf (σ : state) : Prop :=
  (0 <= σ.(L))%Q
  /\ (0 <= σ.(S))%Q
  /\ (forall c, (0 <= σ.(F) c)%Q)
  /\ (0 <= σ.(E))%Q.


(* === Exchange rate ======================================================= *)
(* R_t is always defined as L_t / S_t.
   We will only ever use it under the precondition S_t <> 0. *)
Definition R_rate (σ : state) : tez :=
  σ.(L) / σ.(S).

(* Invariant: when S ≠ 0, R_rate = L/S and L = R*S. *)
Definition exchange_rate_def (σ : state) : Prop :=
  σ.(S) <> 0 ->
    R_rate σ == (σ.(L) / σ.(S)).

Lemma exchange_rate_def_always :
  forall σ, σ.(S) <> 0 -> exchange_rate_def σ.
Proof.
  intros σ HSnz.
  unfold exchange_rate_def.
  intros _.
  unfold R_rate.
  reflexivity.
Qed.

(* === Ledger decomposition ================================================ *)

Definition ledger_decomposition (σ : state) : Prop :=
  exists L_assigned L_unassigned L_escrow,
    σ.(L) == L_assigned + L_unassigned + L_escrow.

Lemma ledger_decomposition_always :
  forall σ, ledger_decomposition σ.
Proof.
   intros σ.
  exists 0%Q, σ.(L), 0%Q.
  simpl.
  (* Goal: σ.(L) == 0 + σ.(L) + 0 *)
  rewrite Qplus_0_l.  (* 0 + L = L *)
  rewrite Qplus_0_r.  (* L + 0 = L *)
  apply Qeq_refl.     (* L == L *)
Qed.

(* === Mintable states ===================================================== *)

(* We introduce a predicate mintable: it characterizes states in which 
   minting occurs only when the exchange rate R_t is strictly positive 
  (i.e., the normal regime, excluding degenerate cases such as 
  S =0 or L = 0 *)
Definition mintable (σ : state) : Prop :=
  (0 < R_rate σ)%Q.

Lemma mintable_R_nonneg :
  forall σ, state_wf σ -> mintable σ -> tez_nonneg (R_rate σ).
Proof.
  intros σ _ Hmint.
  unfold mintable, tez_nonneg in *.
  (* From 0 < R => 0 <= R automatically in Q *)
  apply Qlt_le_weak; exact Hmint.
Qed.

(* === Transitions (Section 2) ============================================= *)

(* 2.2 Deposit and Minting *)

Record deposit_input := {
  dep_amount : tez    (* Δ >= 0 *)
}.

Definition deposit (σ : state) (d : deposit_input) : state :=
  let Δ := d.(dep_amount) in
  let R := R_rate σ in
  (* As mintable σ => R > 0, no need for R=0 case here. *)
  let u := Δ / R in
  {|
    L := σ.(L) + Δ;
    S := σ.(S) + u;
    V := σ.(V);
    fee := σ.(fee);
    cap := σ.(cap);
    F := σ.(F);
    E := σ.(E)
  |}.

(* 2.3 Validator Assignment – axiomatic spec *)

Definition assignment := validator_id -> tez.

Record assignment_valid (σ : state) (A : assignment) : Prop :=
  {
    assignment_capacity :
      forall v, In v σ.(V) -> A v <= σ.(cap) v;
    assignment_consistency :
      let sum :=
          fold_left (fun acc v => acc + A v) σ.(V) 0%Q in
      sum == σ.(L)
  }.

(* 2.4 Reward Accrual *)

Record reward_input := {
  reward_delta : tez  (* Δ_k >= 0 *)
}.

Definition reward (σ : state) (r : reward_input) : state :=
  {|
    L := σ.(L) + r.(reward_delta);
    S := σ.(S);
    V := σ.(V);
    fee := σ.(fee);
    cap := σ.(cap);
    F := σ.(F);
    E := σ.(E)
  |}.

(* 2.5 Redemption and settlement:
   Redeem = burn + freeze; then finalize; then release.
 *)

Record redeem_input := {
  redeem_units : tez;    (* u tokens to burn *)
  redeem_block : block
}.

Definition redeem (σ : state) (r : redeem_input) : state :=
  let u := r.(redeem_units) in
  let R := R_rate σ in
  let v := u * R in
  let c := cycle_of r.(redeem_block) in
  {|
    L := σ.(L) - v;
    S := σ.(S) - u;
    V := σ.(V);
    fee := σ.(fee);
    cap := σ.(cap);
    F := fun k =>
           if Nat.eqb k c
           then σ.(F) k + v
           else σ.(F) k;
    E := σ.(E)
  |}.

Record finalize_input := {
  finalize_cycle : cycle
}.

Definition finalize_bucket (σ : state) (fin : finalize_input) : state :=
  let k := fin.(finalize_cycle) in
  let bucket := σ.(F) k in
  {|
    L := σ.(L);
    S := σ.(S);
    V := σ.(V);
    fee := σ.(fee);
    cap := σ.(cap);
    F := fun c =>
           if Nat.eqb c k
           then 0%Q
           else σ.(F) c;
    E := σ.(E) + bucket
  |}.

Record release_input := {
  release_amount : tez
}.

Definition release (σ : state) (rel : release_input) : state :=
  let a := rel.(release_amount) in
  {|
    L := σ.(L);
    S := σ.(S);
    V := σ.(V);
    fee := σ.(fee);
    cap := σ.(cap);
    F := σ.(F);
    E := σ.(E) - a
  |}.

(* 2.6 Slashing and Penalties *)

Definition pct := Q.  (* ∈ [0,1] typically *)

Definition tez_scale (p : pct) (x : tez) : tez := p * x.

Record slash_input := {
  slash_pct : pct          (* p ∈ [0,1] *)
}.

Definition slash (σ : state) (s : slash_input) : state :=
  let p := s.(slash_pct) in
  let pL := tez_scale p σ.(L) in
  {|
    L := σ.(L) - pL;
    S := σ.(S);
    V := σ.(V);
    fee := σ.(fee);
    cap := σ.(cap);
    F := fun k =>
           let fk := σ.(F) k in
           fk - tez_scale p fk;
    E := σ.(E)
  |}.

(* === Small-step semantics =============================================== *)

Inductive block_event :=
| EvDeposit  (Δ : tez)
| EvReward   (Δ : tez)
| EvRedeem   (u : tez) (b : block)
| EvFinalize (k : cycle)
| EvRelease  (a : tez)
| EvSlash    (p : pct)
| EvNoop.

Inductive step : block_event -> state -> state -> Prop :=
| StepDeposit :
    forall σ Δ,
      step (EvDeposit Δ) σ (deposit σ {| dep_amount := Δ |})
| StepReward :
    forall σ Δ,
      step (EvReward Δ) σ (reward σ {| reward_delta := Δ |})
| StepRedeem :
    forall σ u b,
      step (EvRedeem u b) σ (redeem σ {| redeem_units := u; redeem_block := b |})
| StepFinalize :
    forall σ k,
      step (EvFinalize k) σ (finalize_bucket σ {| finalize_cycle := k |})
| StepRelease :
    forall σ a,
      step (EvRelease a) σ (release σ {| release_amount := a |})
| StepSlash :
    forall σ p,
      step (EvSlash p) σ (slash σ {| slash_pct := p |})
| StepNoop :
    forall σ,
      step EvNoop σ σ.

(* === Invariance lemmas =================================================== *)

(** 1. exchange_rate_def holds for all state S ≠ 0, in particulier after step. *)

Lemma step_preserves_exchange_rate_def :
  forall e σ σ',
    step e σ σ' ->
    σ'.(S) <> 0 ->
    exchange_rate_def σ'.
Proof.
  intros e σ σ' Hstep HSnz.
  apply exchange_rate_def_always; assumption.
Qed.

(** 2. ledger_decomposition : it always exists a decompisition, so 
      decomposition is preserved by step. *)

Lemma step_preserves_ledger_decomposition :
  forall e σ σ',
    step e σ σ' ->
    ledger_decomposition σ'.
Proof.
  intros e σ σ' Hstep.
  apply ledger_decomposition_always.
Qed.

(** 3. deposit Preserves state_wf, given the realistic hypotheses:
      - input state is wf
      - mintable (R_t > 0)
      - Δ >= 0
 *)
Lemma deposit_preserves_state_wf :
  forall σ Δ,
    state_wf σ ->
    mintable σ ->
    tez_nonneg Δ ->
    tez_nonneg (Δ / R_rate σ) ->
    state_wf (deposit σ {| dep_amount := Δ |}).
Proof.
  intros σ Δ Hwf Hmint HΔ Hu_nonneg.
  destruct Hwf as [HL [HS [HF HE]]].
  unfold deposit; simpl.
  (* Δ >= 0, (Δ / R_rate σ) >= 0 *)
  repeat split.
  - (* L' >= 0: L + Δ >= 0 *)
    apply tez_add_nonneg; [exact HL | exact HΔ].
  - (* S' >= 0: S + u >= 0, with u = Δ / R_rate σ *)
    apply tez_add_nonneg; [exact HS | exact Hu_nonneg].
  - (* F' >= 0 *)
    intros c; apply HF.
  - (* E' >= 0 *)
    exact HE.
Qed.

(** 4. Reward preserves state_wf:
      - input state is wf
      - Δ >= 0
 *)

Lemma reward_preserves_state_wf :
  forall σ Δ,
    state_wf σ ->
    tez_nonneg Δ ->
    state_wf (reward σ {| reward_delta := Δ |}).
Proof.
  intros σ Δ Hwf HΔ.
  destruct Hwf as [HL [HS [HF HE]]].
  unfold reward; simpl.
  repeat split.
  - apply tez_add_nonneg; assumption.
  - exact HS.
  - intros c; apply HF.
  - exact HE.
Qed.

(** 5. slash preserves state_wf,
      with as hypotheses:
      - input state is wf
      - p ∈ [0,1]
 *)

Lemma slash_preserves_state_wf :
  forall σ p,
    state_wf σ ->
    0 <= p <= 1 ->
    state_wf (slash σ {| slash_pct := p |}).
Proof.
  intros σ p Hwf Hp.
  destruct Hwf as [HL [HS [HF HE]]].
  unfold slash; simpl.
  set (pL := tez_scale p (L σ)).
  repeat split.
  - (* L' >= 0 : L - pL >= 0 as pL <= L *)
    unfold tez_scale in *.
    apply tez_sub_nonneg.
    + exact HL.
    + apply tez_scale_le; assumption.
  - (* S' >= 0 *)
    exact HS.
  - (* F' >= 0 : for each bucket, fk - p*fk >= 0 *)
    intros k.
    specialize (HF k).
    unfold tez_scale in *.
    apply tez_sub_nonneg.
    + exact HF.
    + apply tez_scale_le; assumption.
  - (* E' >= 0 *)
    exact HE.
Qed.

(** 6. redeem preserves state_wf, under thoses strong hypotheses:
      - wf input state
      - u >= 0
      - R >= 0
      - v = u * R <= L
      - u <= S
   IT is a local forme taking into account economic preconditions: 
   (no more redeem than what exists).
 *)
 Lemma redeem_preserves_state_wf :
  forall σ u b,
    state_wf σ ->
    (0 <= u)%Q ->
    (0 <= R_rate σ)%Q ->
    (u * R_rate σ <= L σ)%Q ->
    (u <= S σ)%Q ->
    state_wf (redeem σ {| redeem_units := u; redeem_block := b |}).
Proof.
  intros σ u b Hwf Hu HR HLe HSle.
  destruct Hwf as [HL [HS [HF HE]]].
  unfold redeem; simpl.
  repeat split.
  - (* L' >= 0: L - u*R >= 0 *)
    apply tez_sub_nonneg; [exact HL | exact HLe].
  - (* S' >= 0: S - u >= 0 *)
    apply tez_sub_nonneg; [exact HS | exact HSle].
  - (* F' >= 0 for all buckets *)
    intros c.
    destruct (Nat.eqb c (cycle_of b)) eqn:Hc; simpl.
    + (* updated bucket: F σ c + u*R *)
      rewrite Hc; simpl.
      apply tez_add_nonneg.
      * apply HF.
      * apply tez_mul_nonneg; assumption.
    + (* untouched buckets *)
      rewrite Hc; simpl.
      apply HF.
  - (* E' >= 0 *)
    exact HE.
Qed.
 
End Celestez.
