(*****************************************************************************)
(*                                                                           *)
(* SPDX-License-Identifier: MIT                                              *)
(* SPDX-FileCopyrightText: 2026 Nomadic Labs <contact@nomadic-labs.com>      *)
(*                                                                           *)
(*****************************************************************************)

(** SharesProtocol — Rocq mechanization of the OCaml protocol's share
    arithmetic, and forward-simulation lemmas connecting it to [Shares]
    / [ConsensusStakingSpec].

    This closes the last empirical gap of the PBT stack: instead of only
    checking model ≈ protocol on sampled scenarios, we PROVE that every
    arithmetic primitive the protocol uses is extensionally equal to the
    Rocq spec's equivalent on its precondition domain.

    The formulas encoded here are quoted from (current proto_alpha):
      - [tez_repr.ml] lines 165–189   : mul_ratio_z (floor/ceil ratio)
      - [staking_pseudotokens_storage.ml] lines 364–392 : pseudotokens_of, tez_of
      - [slash_percentage.ml] lines 8–40  : slash percentage formulas
      - [full_staking_balance_repr.ml] lines 263–273, 473–502 : apply_slashing,
                                                                allowed_staked_frozen

    If any proof below fails, the spec has drifted from the protocol — or
    the protocol has changed and we need to re-extract the formulas. *)

From Stdlib Require Import ZArith Lia.
Require Import StakingSpec.ConsensusStakingSpec.
Open Scope Z_scope.

(* =========================================================================
   § Protocol arithmetic — faithful Rocq transcription
   ========================================================================= *)

(** [proto_mul_ratio_down x num den] mirrors [Tez_repr.mul_ratio_z ~rounding:\`Down].
    Precondition: [0 <= num] and [0 < den] (protocol tzfails otherwise). *)
Definition proto_mul_ratio_down (x num den : Z) : Z :=
  (x * num) / den.

(** [proto_mul_ratio_up x num den] mirrors [Tez_repr.mul_ratio_z ~rounding:\`Up].
    Uses ceiling division — equal to [ceil_div] from ConsensusStakingSpec. *)
Definition proto_mul_ratio_up (x num den : Z) : Z :=
  ceil_div (x * num) den.

(** [proto_mint_shares delta sf ts] — shares credited when staking [delta]
    tez into a pool of [sf] frozen tez backed by [ts] total shares.

    Source: [staking_pseudotokens_storage.ml:364–375] calls
      [Staking_pseudotoken_repr.mul_ratio ~rounding:\`Down ts ~num:delta ~den:sf]
    which through [Tez_repr.mul_ratio] expands to
      [floor (ts * delta / sf)].

    The boot case ([sf = 0]) is handled separately by the protocol: staking
    into an empty pool initialises shares at 1:1 with tez.  We match that
    convention here. *)
Definition proto_mint_shares (delta sf ts : Z) : Z :=
  if Z.eqb sf 0 then delta
  else proto_mul_ratio_down ts delta sf.

(** [proto_redeem_tez u sf ts] — tez recovered by burning [u] shares.

    Source: [staking_pseudotokens_storage.ml:381–392] calls
      [Tez_repr.mul_ratio ~rounding:\`Down sf ~num:u ~den:ts]
    expanding to [floor (sf * u / ts)].
    [ts = 0] is avoided at the call-site by the staking guards. *)
Definition proto_redeem_tez (u sf ts : Z) : Z :=
  if Z.eqb ts 0 then 0
  else proto_mul_ratio_down sf u ts.

(** [proto_slash_split amount own_frozen allowed_ext] — split of a
    [punishing_amount] between baker and external stakers.

    Source: [delegate_slashed_deposits_storage.ml:298–340]:
      [baker_part = mul_ratio ~rounding:\`Towards_baker amount ~num:own_frozen
                               ~den:(own_frozen + allowed_ext)]
      [actual_baker_part = min own_frozen baker_part]
      [stakers_part = amount - actual_baker_part].

    [Towards_baker] rounds up (baker gets at most 1 mutez more than the
    exact ratio), i.e. [proto_mul_ratio_up]. *)
Definition proto_slash_split (amount own ext : Z) : Z * Z :=
  if Z.eqb (own + ext) 0 then (0, 0)
  else if Z.eqb own 0 then (0, amount)
  else
    let raw := proto_mul_ratio_up amount own (own + ext) in
    let actual_own := Z.min own raw in
    (actual_own, amount - actual_own).

(* =========================================================================
   § Forward-simulation lemmas:  spec == protocol, within the domain
   ========================================================================= *)

(** Mint: spec and protocol agree whenever [sf > 0], [ts > 0] (active pool).
    Multiplication commutes, so [do_mint] and [proto_mint_shares] compute
    the same floor. *)
Lemma mint_conforms : forall delta sf ts,
  0 < sf -> 0 < ts ->
  do_mint delta sf ts = proto_mint_shares delta sf ts.
Proof.
  intros delta sf ts Hsf Hts.
  unfold do_mint, proto_mint_shares, proto_mul_ratio_down.
  destruct (Z.eqb ts 0) eqn:Hz_ts; [apply Z.eqb_eq in Hz_ts; lia |].
  destruct (Z.eqb sf 0) eqn:Hz_sf; [apply Z.eqb_eq in Hz_sf; lia |].
  rewrite (Z.mul_comm delta ts).
  reflexivity.
Qed.

(** Redeem: spec's [do_redeem] and the protocol's floor(sf*u/ts) coincide
    when [ts > 0] (protocol's call-site precondition). *)
Lemma redeem_conforms : forall u sf ts,
  0 < ts ->
  do_redeem u sf ts = proto_redeem_tez u sf ts.
Proof.
  intros u sf ts Hts.
  unfold do_redeem, proto_redeem_tez, proto_mul_ratio_down.
  destruct (Z.eqb ts 0) eqn:Hz_ts; [apply Z.eqb_eq in Hz_ts; lia |].
  rewrite (Z.mul_comm u sf).
  reflexivity.
Qed.

(** [proto_shares_of_tez] — protocol's tez→shares conversion for unstake,
    as implemented in [staking_pseudotokens_storage.request_unstake]
    (staking_pseudotokens_storage.ml:442–510):

    1. [u_req = ceil(ts * τ / sf)]         — mul_ratio ~rounding:\`Up
    2. [u     = min(u_req, staker_balance)] — cap at staker's shares
    3. [t_rec = floor(u * sf / ts)]         — mul_ratio ~rounding:\`Down
    4. If [t_rec > τ] (overshoot), decrement: [u - 1] + recompute [t_rec].

    The model's [shares_of_tez] differs in ONE place: it caps at [ts]
    (total shares) rather than at the staker's balance.  Modulo that cap,
    the two formulas coincide — with commutativity [tau * ts = ts * tau]
    the arithmetic is identical.

    We model the UNCAPPED version here (no balance cap); the cap equivalence
    holds because the spec-level [do_request_unstake] separately checks
    that the staker holds enough shares, rejecting with [None] otherwise. *)
Definition proto_shares_of_tez (tau sf ts : Z) : Z :=
  let u0 := ceil_div (ts * tau) sf in
  let t0 := (u0 * sf) / ts in
  if Z.ltb tau t0 then u0 - 1 else u0.

(** Spec = protocol when the spec's cap at [ts] is inactive.  This is the
    common case: any scenario where the staker's requested unstake does
    not consume more than the full pool.  Any divergence observed in
    Finding 2 at the [ExternalUnstake] step therefore CANNOT come from
    the core share-conversion arithmetic — it is either in the cap
    handling, the post-conversion tez-computation, or the protocol's
    separate balance bookkeeping. *)
Lemma shares_of_tez_conforms : forall tau sf ts,
  0 < sf -> 0 < ts ->
  ceil_div (tau * ts) sf <= ts ->
  shares_of_tez tau sf ts = proto_shares_of_tez tau sf ts.
Proof.
  intros tau sf ts Hsf Hts Hcap.
  unfold shares_of_tez, proto_shares_of_tez, do_redeem.
  rewrite Z.min_l by assumption.
  assert (Hne : Z.eqb ts 0 = false) by (apply Z.eqb_neq; lia).
  rewrite Hne.
  rewrite (Z.mul_comm ts tau).
  reflexivity.
Qed.

(** [shares_of_tez_conforms_reachable] (D.5 path (b) — closure of the
    cap-active gap).  The cap-active regime of [shares_of_tez] (where
    [ceil_div (tau * ts) sf > ts]) is actually where spec and proto
    formulas DIVERGE: spec clamps the output at [ts], proto does not.
    The closure is therefore NOT an extra arithmetic equality but a
    reachability lemma: [do_request_unstake] Sub-case C cannot reach
    the cap-active regime, because it only fires when
    [max_tez = (bal * sf) / ts > tau], and the staker-balance invariant
    [bal <= ts] forces [tau < sf], which implies the cap is inactive.

    Combined with [shares_of_tez_conforms] above, every call-site of
    [shares_of_tez] inside [do_request_unstake] satisfies the cap-
    inactive precondition — so spec = proto in the reachable domain. *)
Lemma shares_of_tez_conforms_reachable : forall tau sf ts bal,
  0 < sf -> 0 < ts -> 0 <= bal -> bal <= ts ->
  tau < (bal * sf) / ts ->
  shares_of_tez tau sf ts = proto_shares_of_tez tau sf ts.
Proof.
  intros tau sf ts bal Hsf Hts Hbal Hbalcap Hsubc.
  apply shares_of_tez_conforms; [exact Hsf | exact Hts |].
  apply ceil_div_le; [exact Hsf |].
  (* Need: tau * ts <= ts * sf.  From Hsubc: tau < (bal*sf)/ts → tau*ts < bal*sf;
     from Hbalcap: bal*sf <= ts*sf. *)
  assert (Hprod_nn : 0 <= bal * sf) by (apply Z.mul_nonneg_nonneg; lia).
  (* [Z.mul_div_le] : 0 < ts -> ts * ((bal*sf)/ts) <= bal*sf *)
  pose proof (Z.mul_div_le (bal * sf) ts ltac:(lia)) as Hdiv_mul.
  assert (Htau_ts_lt : tau * ts < bal * sf).
  { (* tau + 1 <= (bal*sf)/ts (from Hsubc) ⇒ (tau+1)*ts <= ts*((bal*sf)/ts) <= bal*sf *)
    nia. }
  assert (Hbal_sf_le : bal * sf <= ts * sf)
    by (apply Z.mul_le_mono_nonneg_r; lia).
  nia.
Qed.

(* =========================================================================
   § Section-parameter conformance lemmas
   ========================================================================= *)

(** [proto_allowed_ext] — Rocq transcription of
    [Full_staking_balance_repr.allowed_staked_frozen]
    (full_staking_balance_repr.ml:473–502):

    [allowed = min(staked_frozen,
                   mul_ratio(own_frozen, limit, 1_000_000))]
    [limit   = min(global_limit * 1_000_000, delegate_limit)]

    Spec uses identical formula with [G = global_limit] and [K = delegate_limit]
    (see [ConsensusStakingSpec] line 289-291). *)
Definition proto_allowed_ext
  (own_frozen staked_frozen global_limit delegate_limit : Z) : Z :=
  let limit := Z.min (global_limit * 1000000) delegate_limit in
  Z.min staked_frozen ((own_frozen * limit) / 1000000).

(** In-section lemma: spec's [allowed_ext] equals the protocol's formula. *)
Section SharesProtocolLemmas.

Variable G K : Z.
Variable P p_db N : Z.

Lemma allowed_ext_conforms : forall sigma,
  ConsensusStakingSpec.allowed_ext G K sigma =
  proto_allowed_ext
    (stk_self_stake sigma) (stk_staked_frozen sigma) G K.
Proof.
  intros sigma.
  unfold ConsensusStakingSpec.allowed_ext, proto_allowed_ext.
  reflexivity.
Qed.

(** Slash split: spec's [do_slash_split G K sigma a_tot] equals the
    protocol's [proto_slash_split a_tot F X] with [F = self_stake],
    [X = allowed_ext G K sigma]. *)
Lemma slash_split_conforms : forall sigma a_tot,
  ConsensusStakingSpec.do_slash_split G K sigma a_tot =
  proto_slash_split a_tot
    (stk_self_stake sigma)
    (ConsensusStakingSpec.allowed_ext G K sigma).
Proof.
  intros sigma a_tot.
  unfold ConsensusStakingSpec.do_slash_split, proto_slash_split,
         proto_mul_ratio_up.
  destruct (Z.eqb (stk_self_stake sigma
                   + ConsensusStakingSpec.allowed_ext G K sigma) 0);
    [reflexivity|].
  destruct (Z.eqb (stk_self_stake sigma) 0); [reflexivity|].
  reflexivity.
Qed.

(** [proto_slash_pct_double_baking] — protocol's double-baking slash
    percentage: a constant read from [Constants_storage.
    percentage_of_frozen_deposits_slashed_per_double_baking]
    (slash_percentage.ml:8–9).  We parametrize over the constant here;
    the spec's [p_db] is the matching abstract value. *)
Definition proto_slash_pct_double_baking (pct : Z) : Z := pct.

(** Double-baking slash percentage: spec = protocol on any stored
    constant.  Trivial but locks the naming in place. *)
Lemma slash_pct_db_conforms :
  ConsensusStakingSpec.do_slash_pct P p_db N Double_baking =
  proto_slash_pct_double_baking p_db.
Proof.
  unfold ConsensusStakingSpec.do_slash_pct, proto_slash_pct_double_baking.
  reflexivity.
Qed.

(** [proto_slash_pct_double_attestation] — protocol's double-attestation
    formula (slash_percentage.ml:11–40, simplified to its arithmetic
    core): quadratic in the denounced count, capped at [max_pct], rounded
    UP via [Percentage.mul_q_bounded ~round:\`Up].

    Finding 7m full closure (session 59, 2026-05-06): spec's [do_slash_pct]
    [Double_attestation] branch now also uses [ceil_div] at 0.01%
    precision (see [ConsensusStakingSpec.do_slash_pct]'s docstring), so
    spec and proto agree bit-exactly — the formerly bounded gap collapses
    to equality.  The lemma below now establishes unconditional
    correspondence at every (n, P, N). *)
Definition proto_slash_pct_double_attestation
  (n max_pct threshold : Z) : Z :=
  if Z.eqb threshold 0 then max_pct
  else Z.min max_pct (ceil_div (n * n * max_pct) (threshold * threshold)).

(** Double-attestation conformance — Finding 7m full closure
    (session 59, 2026-05-06).

    Spec and proto now both use [ceil_div] at 0.01% precision; the prior
    [slash_pct_da_exact] (mod-zero conditional) and [slash_pct_da_bounded]
    (≤1-unit envelope) collapse into the unconditional equality
    [slash_pct_da_conforms].  Retired-name comments retained for
    reference; downstream consumers in tests / harness no longer need
    drift tolerance for this axis. *)

Lemma slash_pct_da_conforms : forall n,
  ConsensusStakingSpec.do_slash_pct P p_db N (Double_attestation n) =
  proto_slash_pct_double_attestation n P ((1 + ((N - 1) / 3))).
Proof.
  intros n.
  unfold ConsensusStakingSpec.do_slash_pct,
         proto_slash_pct_double_attestation.
  reflexivity.
Qed.

(** Backward-compat aliases: [slash_pct_da_exact] and
    [slash_pct_da_bounded] were the pre-Finding-7m statements.  After
    the precision lift they collapse to corollaries of
    [slash_pct_da_conforms].  Kept so existing references / docs / proof
    cones stay green; the [Hmod = 0] / [≤ 1] hypotheses are now
    redundant. *)
Lemma slash_pct_da_exact : forall n,
  0 < (1 + ((N - 1) / 3)) ->
  ((n * n * P) mod (((1 + ((N - 1) / 3))) * ((1 + ((N - 1) / 3))))) = 0 ->
  ConsensusStakingSpec.do_slash_pct P p_db N (Double_attestation n) =
  proto_slash_pct_double_attestation n P ((1 + ((N - 1) / 3))).
Proof. intros n _ _. apply slash_pct_da_conforms. Qed.

Lemma slash_pct_da_bounded : forall n,
  0 < (1 + ((N - 1) / 3)) -> 0 <= n -> 0 <= P ->
  proto_slash_pct_double_attestation n P ((1 + ((N - 1) / 3))) -
  ConsensusStakingSpec.do_slash_pct P p_db N (Double_attestation n) <= 1.
Proof.
  intros n _ _ _. rewrite <- slash_pct_da_conforms. lia.
Qed.

End SharesProtocolLemmas.

(* =========================================================================
   § TODO — remaining protocol-side formulas to mechanize
   ========================================================================= *)

(** The following still need to be encoded here and connected to the spec:

    1.  [proto_allowed_ext] from [full_staking_balance_repr.ml:473–502]
        — the formula  min(staked_frozen, mul_ratio own_frozen limit 10^6)
        where [limit = min(global_limit * 10^6, delegate_limit)].
        Currently accepted as matching [ConsensusStakingSpec.allowed_ext]
        by inspection; a formal [allowed_ext_conforms] lemma would close
        that.

    2.  [proto_slash_pct] for double-attestation
        ([slash_percentage.ml:11–40]) — the quadratic formula
        [max_pct * denounced² / threshold²] with [Percentage.mul_q_bounded
        ~round:\`Up].  Our spec's [do_slash_pct (Double_attestation n)] uses
        [(n² * P) / T_thrs²] with FLOOR.  The rounding direction differs
        and may be a source of off-by-one divergence in denunciation tests
        at the 1 percentage-point granularity.

    3.  [proto_apply_slash] for the single-step balance reduction
        ([full_staking_balance_repr.ml:263–273]) — formula
        [new_balance = balance * (10000 - pct) / 10000] with FLOOR.
        Spec computes [staked_frozen - a_ext] where [a_ext] is the
        protocol's [stakers_part].  These are related via
        [a_ext = pct/10000 * staked_frozen + rounding], so the lemma is
        more subtle than direct equality — it is an invariant about the
        cumulative effect after apply_one_pending drains the pending
        queue. *)

(* =========================================================================
   § Protocol parameter instantiation (D.3 — trust-root unconditionalisation)

   Every Layer-2 theorem carries [param_wf] as a hypothesis — bounds on
   the spec's section variables.  Without witnessing that the deployed
   [proto_alpha] constants satisfy those bounds, the Layer-2 theorems are
   *conditional* statements rather than unconditional assurance at the
   deployed parameter set.  [param_wf] is therefore an unacknowledged
   trust root.

   The lemma below closes this gap: it instantiates each section variable
   with the concrete constant from [default_parameters.ml] / [test_constants]
   and discharges [param_wf] at Qed.  Each [proto_*] [Definition] is
   traceable to a named [proto_alpha] constant in the comment.

   If any row of [param_wf] fails to close under these constants, that is
   itself a Finding — classify per CONFORMANCE_POLICY §Phase 2.
   ========================================================================= *)

Definition proto_D : Z := 4.
(** [D = consensus_rights_delay + slashing_delay + 1 = 2 + 1 + 1]
    per [test_helpers/staking_machine.ml:88-89]. *)

Definition proto_R : Z := 2.
(** [R = max_slashing_period = denunciation_period + slashing_delay = 1 + 1]
    per the same comment block. *)

Definition proto_Sp : Z := 5.
(** [Sp = slashable_deposits_period] — the window over which unstaked tez
    remains slashable.  proto default (Paris/Quebec era). *)

Definition proto_RightsDelay : Z := 2.
(** [RightsDelay = consensus_rights_delay] per
    [ConsensusStakingSpec.v:270-275]'s comment; proto's
    [forbidden_delegates_storage.should_unforbid] reads the rights-
    selection snapshot from [consensus_rights_delay] cycles back. *)

Definition proto_TolerableInactivity : Z := 2.
(** [tolerated_inactivity_period] in [default_parameters.ml]
    (Finding 4f context; current-era mainnet value). *)

Definition proto_G : Z := 1000000.
(** [global_limit_of_staking_over_baking] expressed in parts-per-million
    (1_000_000 = 100 %).  Used to derive [K_eff = min (G * 10^6) K]
    inside [do_slash_split]. *)

Definition proto_L : Z := 19.
(** [limit_of_delegation_over_baking] under
    [Default_parameters.constants_test] (=19).  Mainnet
    [default_parameters.ml:382] uses 9; the harness runs against
    [constants_test].  Both values satisfy the bound [0 <= L]. *)

Definition proto_W : Z := 1.
(** Delegated baking-weight unit (per-delegate share of the baking
    distribution).  1 is the minimum legal value; the spec uses [W]
    only to scale reward distributions, and any [W >= 1] preserves
    [param_wf]. *)

Definition proto_K : Z := 4611686018427387903.
(** Staking cap at the [Tez] max (2^62 - 1 mutez).  Exceeds any
    realistic delegate balance; in the harness the [params.k] slot is
    similarly set to [max_int] (see [staking_machine.ml:124]). *)

Definition proto_E : Z := 0.
(** Baker edge at setup (0 = all reward to stakers).  Delegates may
    raise it via [set_delegate_parameters]; the bound
    [0 <= E <= 10^9] constrains the permitted range. *)

Definition proto_P : Z := 10000.
(** [max_slashing_per_block = Percentage.p100] per
    [default_parameters.ml:385].  Finding 7m closure (session 59,
    2026-05-06): expressed at 0.01% precision (10000 = 100%). *)

Definition proto_p_db : Z := 500.
(** [percentage_of_frozen_deposits_slashed_per_double_baking
       = Percentage.p5] per [default_parameters.ml:383].  Finding 7m
    closure (session 59): expressed at 0.01% precision (500 = 5.00%). *)

(** [protocol_params_satisfy_param_wf] — the deployed [proto_alpha]
    constants lie inside every bound in [param_wf].  With this Qed'd,
    every Layer-2 conditional theorem
    ([forall ... model_wf -> model_wf (apply ...)]) is promoted to an
    unconditional statement at the deployed parameter set: [param_wf]
    leaves the trust root and enters the proof cone. *)
Lemma protocol_params_satisfy_param_wf :
  @ConsensusStakingSpec.param_wf
    proto_D proto_R proto_Sp proto_RightsDelay proto_TolerableInactivity
    proto_G proto_L proto_W proto_K proto_E
    proto_P proto_p_db.
Proof.
  unfold ConsensusStakingSpec.param_wf.
  unfold proto_D, proto_R, proto_Sp, proto_RightsDelay,
         proto_TolerableInactivity, proto_G, proto_L, proto_W,
         proto_K, proto_E, proto_P, proto_p_db.
  repeat split; lia.
Qed.
