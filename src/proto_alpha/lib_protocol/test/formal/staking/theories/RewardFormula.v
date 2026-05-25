(** RewardFormula — Phase 6.6.1: per-block reward issuance.

    Spec-side translation of [proto_alpha/lib_protocol/delegate_rewards.ml]
    [tez_from_weights].  Computes the per-block tez amount issued for a
    given reward kind (fixed-portion baking, bonus baking, attesting),
    parameterised by:

    - the issuance weights record (proto's [Constants_parametric_repr
      .issuance_weights] mirror);
    - block delay in seconds;
    - an adaptive-issuance coefficient (rational num/den), default 1
      (no AI scaling).  Phase 6.6.3 will compute this from the
      network staked-ratio.

    Out of scope here (Phase 6.6.2+):
    - injecting these reward amounts into [do_reward_net] in the
      harness;
    - validating the formula against proto via a conformance test;
    - the adaptive-issuance fixed-point itself.

    Convention: all amounts are mutez (1 tez = 10^6 mutez).  We use
    [Z] throughout to match the per-baker spec; [proto_alpha] uses
    [Tez_repr.t] (Int64 mutez) and [Period_repr.t] (Int64 seconds)
    but we abstract these as [Z] integers since at the spec layer
    we don't need the boxed-int safety. *)

From Stdlib Require Import ZArith List Bool Lia.
Import ListNotations.
Open Scope Z_scope.

(* =========================================================================
   § Issuance-weights record (proto's [issuance_weights])
   ========================================================================= *)

Record issuance_weights : Type := {
  iw_base_total_issued_per_minute : Z;
  iw_baking_reward_fixed_portion_weight : Z;
  iw_baking_reward_bonus_weight : Z;
  iw_attesting_reward_weight : Z;
  (** [iw_other_weights_sum] folds together the weights for
      seed-nonce-revelation, VDF revelation, and DAL — which are
      out of scope for the staking-baker spec but contribute to
      [sum_weights] (the divisor) and so must be retained
      faithfully.  Setting this to [0] reproduces a "no other
      reward kinds" parameter set. *)
  iw_other_weights_sum : Z;
}.

(** [sum_weights] mirrors proto's normalisation denominator. *)
Definition sum_weights (w : issuance_weights) : Z :=
  iw_baking_reward_fixed_portion_weight w
  + iw_baking_reward_bonus_weight w
  + iw_attesting_reward_weight w
  + iw_other_weights_sum w.

(* =========================================================================
   § Per-block reward components

   Direct translation of proto's reward pipeline:

     base_rewards = floor(base_total_issued_per_minute * weight
                          * block_delay_seconds / (sum_weights * 60))
                  (proto's [tez_from_weights] via [Tez_repr.mul_ratio
                   ~rounding:`Down])
     reward       = floor(base_rewards * ai_coeff_num / ai_coeff_den)
                  (proto's [reward_from_constants] via [Tez_repr.mul_q
                   ~rounding:`Down])

   Phase 6.6.5 fix (session 33n): the previous single floor-division
   form [floor(base*weight*delay*num / (sw*60*den))] mathematically
   exceeds proto's two-stage [floor(floor(a/b) * c / d)] whenever the
   first stage has a rounding remainder, accumulating a tiny
   over-credit per block (~24K mutez over the 144-block Phase 6.4
   reproducer trajectory).  The two-stage form here matches proto
   exactly.
   ========================================================================= *)

Definition tez_from_weights
    (w : issuance_weights) (weight : Z) (block_delay_seconds : Z)
    (ai_coeff_num ai_coeff_den : Z) : Z :=
  let base := iw_base_total_issued_per_minute w in
  let sw := sum_weights w in
  let stage1_denom := sw * 60 in
  if Z.eqb stage1_denom 0 then 0
  else
    let base_rewards := (base * weight * block_delay_seconds) / stage1_denom in
    if Z.eqb ai_coeff_den 0 then 0
    else (base_rewards * ai_coeff_num) / ai_coeff_den.

(** Per-block fixed-portion reward (the baking_reward_fixed_portion
    weight, AI-adjusted).  Paid to the block proposer regardless of
    attestation inclusion. *)
Definition per_block_fixed_reward
    (w : issuance_weights) (block_delay_seconds : Z)
    (ai_coeff_num ai_coeff_den : Z) : Z :=
  tez_from_weights w (iw_baking_reward_fixed_portion_weight w)
                     block_delay_seconds ai_coeff_num ai_coeff_den.

(** Per-block bonus reward credited to the block proposer,
    proportional to the [slots_attested / committee_size] ratio of
    attestations included in the block.  Mirrors proto's
    [baking_reward_bonus_per_slot * slots_attested] paid in
    [Apply.apply_manager_operations] (and the bonus paid by
    [Block.finalize] for finalised blocks).

    [committee_size = 0] degenerates to zero (avoids div-by-zero in
    pathological parameter sets).  [slots_attested = 0] degenerates
    to zero (no attestations included → no bonus). *)
Definition per_block_bonus_reward
    (w : issuance_weights) (block_delay_seconds : Z)
    (ai_coeff_num ai_coeff_den : Z)
    (slots_attested committee_size : Z) : Z :=
  let full :=
    tez_from_weights w (iw_baking_reward_bonus_weight w)
                       block_delay_seconds ai_coeff_num ai_coeff_den
  in
  if Z.eqb committee_size 0 then 0
  else (* Phase 7 (session 41, 2026-05-04): match proto's per-slot
          rounding.  Proto's [Apply.apply_manager_operations] credits
          [bonus_per_slot * slots_attested] where
          [bonus_per_slot = floor(full_bonus / committee_size)] is
          floored ONCE per slot, then multiplied by [slots_attested].
          The previous formulation [(full * slots) / committee_size]
          floored once per BLOCK, losing 0 when [slots = committee_size].
          Per-block diff: [full mod committee_size] mutez (= 21 on the
          Phase 6.4 reproducer's [test_constants_with_issuance_and_
          attestations]).  Closes the +19 mutez residual on baker_0
          stk_self_stake at end of build(). *)
       (full / committee_size) * slots_attested.

(** Per-block reward credited to the BLOCK PROPOSER specifically.

    Phase 6.6.6 (2026-05-01): includes the bonus term, gated by
    [slots_attested / committee_size].  Closes the −3853 mutez
    Phase 6.4 residual under Path M (mainnet-equivalent threshold +
    full attestation injection on every block, where slots_attested
    = committee_size on every block ≥ 2).

    Pre-Phase 6.6.6: returned only [baking_reward_fixed_portion]
    (correct under [consensus_threshold_size = 0] where proto bakes
    blocks without attestations included).  The bonus deferral noted
    in the original Phase 6.6.3 finding (session 33i) — "modelling
    attestation slot counts per block, deferred to Phase 6.6.5" — was
    never closed; this is its delayed implementation. *)
Definition per_block_proposer_reward
    (w : issuance_weights) (block_delay_seconds : Z)
    (ai_coeff_num ai_coeff_den : Z)
    (slots_attested committee_size : Z) : Z :=
  per_block_fixed_reward w block_delay_seconds ai_coeff_num ai_coeff_den
  + per_block_bonus_reward w block_delay_seconds ai_coeff_num ai_coeff_den
                           slots_attested committee_size.

(** Per-block aggregate reward issued at full attestation
    (fixed + full bonus + attesting).  Useful as a sanity total when
    tracking issuance-scale invariants; not used for per-baker credit.
    Independent of [per_block_proposer_reward] post-6.6.6. *)
Definition per_block_baker_reward
    (w : issuance_weights) (block_delay_seconds : Z)
    (ai_coeff_num ai_coeff_den : Z) : Z :=
  tez_from_weights w (iw_baking_reward_fixed_portion_weight w)
                     block_delay_seconds ai_coeff_num ai_coeff_den
  + tez_from_weights w (iw_baking_reward_bonus_weight w)
                       block_delay_seconds ai_coeff_num ai_coeff_den
  + tez_from_weights w (iw_attesting_reward_weight w)
                       block_delay_seconds ai_coeff_num ai_coeff_den.

(* =========================================================================
   § Sanity lemmas
   ========================================================================= *)

(** [tez_from_weights] is non-negative under standard assumptions on
    inputs.  Reused below to factor the per-block lemmas. *)
Lemma tez_from_weights_nonneg :
  forall w weight bd num den,
    0 <= iw_base_total_issued_per_minute w ->
    0 <= weight ->
    0 <= iw_baking_reward_fixed_portion_weight w ->
    0 <= iw_baking_reward_bonus_weight w ->
    0 <= iw_attesting_reward_weight w ->
    0 <= iw_other_weights_sum w ->
    0 <= bd ->
    0 <= num ->
    0 < den ->
    0 <= tez_from_weights w weight bd num den.
Proof.
  intros w weight bd num den Hb Hweight Hf Hbo Ha Ho Hbd Hnum Hden.
  unfold tez_from_weights.
  set (sw := sum_weights w).
  assert (0 <= sw) as Hsw.
  { unfold sw, sum_weights. lia. }
  set (sw60 := sw * 60).
  assert (0 <= sw60) as Hsw60_nn.
  { unfold sw60. apply Z.mul_nonneg_nonneg; [exact Hsw | lia]. }
  destruct (Z.eqb sw60 0) eqn:H_sw60_z; [apply Z.le_refl|].
  destruct (Z.eqb den 0) eqn:Hden_z; [apply Z.le_refl|].
  apply Z.eqb_neq in H_sw60_z, Hden_z.
  assert (0 < sw60) as Hsw60_pos by lia.
  assert (0 < den) as Hden_pos by lia.
  apply Z.div_pos; [|exact Hden_pos].
  apply Z.mul_nonneg_nonneg; [|exact Hnum].
  apply Z.div_pos; [|exact Hsw60_pos].
  apply Z.mul_nonneg_nonneg; [|exact Hbd].
  apply Z.mul_nonneg_nonneg; [exact Hb | exact Hweight].
Qed.

(** [tez_from_weights] yields zero when [base_total_issued_per_minute]
    is zero — the [test_constants] (zero-issuance) case. *)
Lemma tez_from_weights_zero_base :
  forall w weight bd num den,
    iw_base_total_issued_per_minute w = 0 ->
    tez_from_weights w weight bd num den = 0.
Proof.
  intros w weight bd num den Hbase.
  unfold tez_from_weights.
  rewrite Hbase.
  destruct (Z.eqb (sum_weights w * 60) 0) eqn:Hsw60; [reflexivity|].
  destruct (Z.eqb den 0) eqn:Hden; [reflexivity|].
  replace (0 * weight * bd) with 0 by ring.
  rewrite (Z.div_0_l (sum_weights w * 60)) by lia.
  replace (0 * num) with 0 by ring.
  rewrite (Z.div_0_l den) by lia.
  reflexivity.
Qed.

(** Trivial: zero base issuance → zero reward.  Sanity-checks that
    setting [base_total_issued_per_minute = 0] (the [test_constants]
    case) cannot accidentally produce non-zero rewards. *)
Lemma per_block_baker_reward_zero_base :
  forall w bd num den,
    iw_base_total_issued_per_minute w = 0 ->
    per_block_baker_reward w bd num den = 0.
Proof.
  intros w bd num den Hbase.
  unfold per_block_baker_reward.
  rewrite (tez_from_weights_zero_base _ _ _ _ _ Hbase).
  rewrite (tez_from_weights_zero_base _ _ _ _ _ Hbase).
  rewrite (tez_from_weights_zero_base _ _ _ _ _ Hbase).
  reflexivity.
Qed.

(** Per-block aggregate reward is non-negative when all inputs are
    non-negative. *)
Lemma per_block_baker_reward_nonneg :
  forall w bd num den,
    0 <= iw_base_total_issued_per_minute w ->
    0 <= iw_baking_reward_fixed_portion_weight w ->
    0 <= iw_baking_reward_bonus_weight w ->
    0 <= iw_attesting_reward_weight w ->
    0 <= iw_other_weights_sum w ->
    0 <= bd ->
    0 <= num ->
    0 < den ->
    0 <= per_block_baker_reward w bd num den.
Proof.
  intros w bd num den Hb Hf Hbo Ha Ho Hbd Hnum Hden.
  unfold per_block_baker_reward.
  apply Z.add_nonneg_nonneg.
  - apply Z.add_nonneg_nonneg.
    + apply tez_from_weights_nonneg; auto.
    + apply tez_from_weights_nonneg; auto.
  - apply tez_from_weights_nonneg; auto.
Qed.

(** Per-block proposer reward is non-negative when all inputs are
    non-negative.  Required for downstream [apply_reward] proofs that
    consume [rho] from [per_block_proposer_reward].  The bonus term
    requires [slots_attested] non-negative (zero attestations →
    bonus = 0) and [committee_size] non-negative (zero committee
    size degenerates the bonus term to zero by the definition's
    [Z.eqb committee_size 0] guard). *)
Lemma per_block_proposer_reward_nonneg :
  forall w bd num den slots_attested committee_size,
    0 <= iw_base_total_issued_per_minute w ->
    0 <= iw_baking_reward_fixed_portion_weight w ->
    0 <= iw_baking_reward_bonus_weight w ->
    0 <= iw_attesting_reward_weight w ->
    0 <= iw_other_weights_sum w ->
    0 <= bd ->
    0 <= num ->
    0 < den ->
    0 <= slots_attested ->
    0 <= committee_size ->
    0 <= per_block_proposer_reward w bd num den slots_attested committee_size.
Proof.
  intros w bd num den slots committee
         Hb Hf Hbo Ha Ho Hbd Hnum Hden Hslots Hcomm.
  unfold per_block_proposer_reward, per_block_fixed_reward,
         per_block_bonus_reward.
  apply Z.add_nonneg_nonneg.
  - apply tez_from_weights_nonneg; auto.
  - destruct (Z.eqb committee 0) eqn:Hcz; [apply Z.le_refl|].
    apply Z.eqb_neq in Hcz.
    assert (0 < committee) as Hcpos by lia.
    apply Z.mul_nonneg_nonneg; [|exact Hslots].
    apply Z.div_pos; [|exact Hcpos].
    apply tez_from_weights_nonneg; auto.
Qed.
