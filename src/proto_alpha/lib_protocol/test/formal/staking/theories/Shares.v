(** Shares — Operations and invariants for the staking-share (a.k.a.
    pseudotoken) subsystem.

    Defines the three state transitions (stake, request_unstake, apply_slash)
    directly from the mathematical specification in SPEC.md §3.3, and proves
    that Invariant I1 (share supply conservation) is preserved by all three.

    All arithmetic uses [Z] (arbitrary-precision integers) with Euclidean
    division ([Z.div], rounding toward zero = floor for non-negative values).

    NOTE (2026-04-21): the module was renamed from [Pseudotokens] to match
    the "staking shares" terminology used in Tezos docs and UI.  The spec
    still uses "pseudotoken" in some identifiers and property names for
    historical continuity; both terms are synonymous. *)

From Stdlib Require Import ZArith List Bool Lia.
Require Import StakingTypes.
Open Scope Z_scope.

(* =========================================================================
   Conversion functions
   ========================================================================= *)

(** [tez_of_pseudotokens st pts] — the tez value of [pts] pseudotokens.

    When [total_pseudotokens = 0] the state is empty and we use 1:1.
    Otherwise: [⌊pts × staked_frozen / total_pseudotokens⌋]. *)
Definition tez_of_pseudotokens (st : pt_state) (pts : Z) : Z :=
  if Z.eqb st.(total_pseudotokens) Z.zero
  then pts
  else Z.div (Z.mul pts st.(staked_frozen)) st.(total_pseudotokens).

(** [pseudotokens_of_tez st tez] — pseudotokens corresponding to [tez].

    When [total_pseudotokens = 0]: 1:1 initialisation.
    Otherwise: [⌊tez × total_pseudotokens / staked_frozen⌋]. *)
Definition pseudotokens_of_tez (st : pt_state) (tez : Z) : Z :=
  if Z.eqb st.(total_pseudotokens) Z.zero
  then tez
  else Z.div (Z.mul tez st.(total_pseudotokens)) st.(staked_frozen).

(* =========================================================================
   State transitions
   ========================================================================= *)

(** [stake st staker tez] — mint pseudotokens for [tez] deposited by [staker].

    1. Compute [pts = pseudotokens_of_tez st tez].
    2. Add [pts] to [staker]'s balance and to [total_pseudotokens].
    3. Add [tez] to [staked_frozen]. *)
Definition stake (st : pt_state) (staker : address) (tez : Z) : pt_state :=
  let pts := pseudotokens_of_tez st tez in
  let cur := staker_lookup staker st.(stakers) in
  {|
    total_pseudotokens := Z.add st.(total_pseudotokens) pts;
    staked_frozen      := Z.add st.(staked_frozen) tez;
    stakers            := staker_update staker (Z.add cur pts) st.(stakers);
  |}.

(** [request_unstake st staker tez] — burn pseudotokens for [tez] withdrawn.

    1. Compute [pts = pseudotokens_of_tez st tez] (tokens to burn).
    2. Compute [actual_tez = tez_of_pseudotokens st pts] (tez returned; ≤ tez).
    3. Subtract [pts] from [staker]'s balance and from [total_pseudotokens].
    4. Subtract [actual_tez] from [staked_frozen].

    Precondition (not enforced here): [pts ≤ staker_lookup staker st.(stakers)]. *)
Definition request_unstake (st : pt_state) (staker : address) (tez : Z)
    : pt_state :=
  let pts        := pseudotokens_of_tez st tez in
  let actual_tez := tez_of_pseudotokens st pts in
  let cur        := staker_lookup staker st.(stakers) in
  {|
    total_pseudotokens := Z.sub st.(total_pseudotokens) pts;
    staked_frozen      := Z.sub st.(staked_frozen) actual_tez;
    stakers            := staker_update staker (Z.sub cur pts) st.(stakers);
  |}.

(** [apply_slash st pct] — reduce [staked_frozen] by [⌊staked_frozen × pct / 10000⌋].

    [pct] is a percentage with precision 0.01% (10000 = 100%).
    [total_pseudotokens] is intentionally unchanged: slashing reduces the tez
    value of each pseudotoken uniformly, not the token counts. *)
Definition apply_slash (st : pt_state) (pct : Z) : pt_state :=
  let slash_tez := Z.div (Z.mul st.(staked_frozen) pct) 10000%Z in
  {|
    total_pseudotokens := st.(total_pseudotokens);
    staked_frozen      := Z.sub st.(staked_frozen) slash_tez;
    stakers            := st.(stakers);
  |}.

(* =========================================================================
   Invariants
   ========================================================================= *)

(** I1 — Pseudotoken conservation:
    [staker_sum st.(stakers) = st.(total_pseudotokens)]. *)
Definition check_i1 (st : pt_state) : bool :=
  Z.eqb (staker_sum st.(stakers)) st.(total_pseudotokens).

(** I2 — Non-negativity: all per-staker balances and total are ≥ 0. *)
Definition check_i2 (st : pt_state) : bool :=
  forallb (fun kv => Z.leb Z.zero (snd kv)) st.(stakers)
  && Z.leb Z.zero st.(total_pseudotokens).

(* =========================================================================
   Key lemma: staker_sum under staker_update
   ========================================================================= *)

(** [staker_update] replaces the old value at key [a] with [v].
    The net change to the sum is [v - staker_lookup a m]. *)
Lemma staker_sum_update :
  forall (a : address) (v : Z) (m : staker_map),
  staker_sum (staker_update a v m) =
    Z.add (Z.sub (staker_sum m) (staker_lookup a m)) v.
Proof.
  intros a v m.
  induction m as [| [k w] rest IH].
  - (* Base case: empty map — staker_update inserts (a, v). *)
    cbn [staker_update staker_sum staker_lookup].
    rewrite Z.add_0_r, Z.sub_diag, Z.add_0_l. reflexivity.
  - (* Inductive case: (k, w) :: rest. *)
    cbn [staker_update staker_sum staker_lookup].
    destruct (address_eqb a k) eqn:Heq.
    + (* a = k: replace w with v at the head. *)
      cbn [staker_sum]. lia.
    + (* a ≠ k: recurse on rest. *)
      cbn [staker_sum]. rewrite IH. lia.
Qed.

(* =========================================================================
   I1 preservation theorems
   ========================================================================= *)

(** [stake] preserves I1. *)
Theorem stake_preserves_i1 :
  forall (st : pt_state) (staker : address) (tez : Z),
  check_i1 st = true ->
  check_i1 (stake st staker tez) = true.
Proof.
  intros st staker tez Hi1.
  unfold check_i1 in *.
  apply Z.eqb_eq in Hi1.
  apply Z.eqb_eq.
  unfold stake. simpl.
  rewrite staker_sum_update.
  lia.
Qed.

(** [request_unstake] preserves I1.

    Requires [pts ≤ staker_lookup staker st.(stakers)] (the staker has enough
    pseudotokens to burn).  This is not enforced by the definition — the
    precondition is ensured by the protocol's validation layer. *)
Theorem request_unstake_preserves_i1 :
  forall (st : pt_state) (staker : address) (tez : Z),
  check_i1 st = true ->
  check_i1 (request_unstake st staker tez) = true.
Proof.
  intros st staker tez Hi1.
  unfold check_i1 in *.
  apply Z.eqb_eq in Hi1.
  apply Z.eqb_eq.
  unfold request_unstake. simpl.
  rewrite staker_sum_update.
  lia.
Qed.

(** [apply_slash] preserves I1 trivially: it does not change [total_pseudotokens]
    or the [stakers] map. *)
Theorem apply_slash_preserves_i1 :
  forall (st : pt_state) (pct : Z),
  check_i1 st = true ->
  check_i1 (apply_slash st pct) = true.
Proof.
  intros st pct Hi1.
  unfold check_i1, apply_slash. simpl.
  exact Hi1.
Qed.

(* =========================================================================
   Utility: pseudotokens_of_tez 0 = 0
   ========================================================================= *)

Lemma pseudotokens_of_tez_zero :
  forall (st : pt_state),
  pseudotokens_of_tez st Z.zero = Z.zero.
Proof.
  intros st.
  unfold pseudotokens_of_tez.
  destruct (Z.eqb st.(total_pseudotokens) Z.zero) eqn:H.
  - reflexivity.
  - simpl. reflexivity.
Qed.

(* =========================================================================
   I1 holds for the empty state
   ========================================================================= *)

Lemma empty_state_i1 : check_i1 empty_pt_state = true.
Proof.
  unfold check_i1, empty_pt_state. simpl. reflexivity.
Qed.

(* =========================================================================
   Helper lemmas for I2
   ========================================================================= *)

(** [staker_lookup] returns a value present in the map or 0; if all map values
    satisfy [P], then [staker_lookup a m] satisfies [P] as well (with fallback
    0 satisfying any predicate that holds of 0). *)
Lemma staker_lookup_nonneg :
  forall (a : address) (m : staker_map),
  forallb (fun kv => Z.leb Z.zero (snd kv)) m = true ->
  Z.zero <= staker_lookup a m.
Proof.
  intros a m Hm.
  induction m as [| [k v] rest IH].
  - (* base: staker_lookup a [] = Z.zero *)
    cbn [staker_lookup]. change Z.zero with 0. lia.
  - cbn [forallb snd] in Hm.
    apply andb_true_iff in Hm as [Hv Hrest].
    cbn [staker_lookup].
    destruct (address_eqb a k).
    + apply Z.leb_le. exact Hv.
    + apply IH. exact Hrest.
Qed.

(** [staker_sum m] is non-negative when all per-staker balances are ≥ 0. *)
Lemma staker_sum_nonneg :
  forall (m : staker_map),
  forallb (fun kv => Z.leb Z.zero (snd kv)) m = true ->
  Z.zero <= staker_sum m.
Proof.
  intros m Hm.
  induction m as [| [k v] rest IH].
  - (* base: staker_sum [] = Z.zero *)
    cbn [staker_sum]. change Z.zero with 0. lia.
  - cbn [forallb snd] in Hm.
    apply andb_true_iff in Hm as [Hv Hrest].
    cbn [staker_sum].
    apply Z.add_nonneg_nonneg.
    + apply Z.leb_le. exact Hv.
    + apply IH. exact Hrest.
Qed.

(** [forallb P] is preserved by [staker_update a v m] when [P v] holds. *)
Lemma forallb_staker_update :
  forall (P : Z -> bool) (a : address) (v : Z) (m : staker_map),
  forallb (fun kv => P (snd kv)) m = true ->
  P v = true ->
  forallb (fun kv => P (snd kv)) (staker_update a v m) = true.
Proof.
  intros P a v m Hm Hv.
  induction m as [| [k w] rest IH].
  - (* base: staker_update inserts (a, v) into the empty map *)
    cbn [staker_update forallb snd]. rewrite Hv. reflexivity.
  - cbn [staker_update].
    destruct (address_eqb a k) eqn:Heq.
    + (* a = k: replace head value w → v *)
      cbn [forallb snd].
      cbn [forallb snd] in Hm.
      apply andb_true_iff in Hm as [_ Hrest].
      rewrite Hv, Hrest. reflexivity.
    + (* a ≠ k: recurse *)
      cbn [forallb snd].
      cbn [forallb snd] in Hm.
      apply andb_true_iff in Hm as [Hw Hrest].
      rewrite Hw. simpl.
      apply IH. exact Hrest.
Qed.

(** [pseudotokens_of_tez] is non-negative when tez, total_pseudotokens, and
    staked_frozen are all non-negative.  Uses [Z.div_pos] for the positive
    denominator case and [Zdiv_0_r] for the zero denominator case. *)
Lemma pseudotokens_of_tez_nonneg :
  forall (st : pt_state) (tez : Z),
  0 <= tez ->
  0 <= st.(total_pseudotokens) ->
  0 <= st.(staked_frozen) ->
  0 <= pseudotokens_of_tez st tez.
Proof.
  intros st tez Htez Htotal Hfrozen.
  unfold pseudotokens_of_tez.
  destruct (Z.eqb st.(total_pseudotokens) Z.zero) eqn:Heq.
  - (* total_pseudotokens = 0: returns tez directly *)
    exact Htez.
  - (* total_pseudotokens ≠ 0: returns (tez × total_pseudotokens) / staked_frozen *)
    destruct (Z.eq_dec st.(staked_frozen) Z.zero) as [Hzero | Hnzero].
    + (* staked_frozen = 0: Z.div x 0 = 0 by Zdiv_0_r *)
      rewrite Hzero, Zdiv_0_r. lia.
    + (* staked_frozen > 0: apply Z.div_pos *)
      apply Z.div_pos.
      * (* 0 <= tez × total_pseudotokens *)
        apply Z.mul_nonneg_nonneg.
        -- exact Htez.
        -- exact Htotal.
      * (* 0 < staked_frozen *)
        change Z.zero with 0 in Hnzero.
        lia.
Qed.

(* =========================================================================
   I2 preservation theorems
   ========================================================================= *)

(** I2 holds for the empty state. *)
Lemma empty_state_i2 : check_i2 empty_pt_state = true.
Proof.
  unfold check_i2, empty_pt_state. simpl. reflexivity.
Qed.

(** [stake] preserves I2.

    Requires [tez ≥ 0] and [staked_frozen ≥ 0] as explicit preconditions;
    [total_pseudotokens ≥ 0] is extracted from [check_i2 st]. *)
Theorem stake_preserves_i2 :
  forall (st : pt_state) (staker : address) (tez : Z),
  check_i2 st = true ->
  0 <= tez ->
  0 <= st.(staked_frozen) ->
  check_i2 (stake st staker tez) = true.
Proof.
  intros st staker tez Hi2 Htez Hfrozen.
  unfold check_i2 in *.
  apply andb_true_iff in Hi2 as [Hforall Htotal].
  apply Z.leb_le in Htotal.
  change Z.zero with 0 in Htotal.
  assert (Hpts : 0 <= pseudotokens_of_tez st tez).
  { apply pseudotokens_of_tez_nonneg; [exact Htez | exact Htotal | exact Hfrozen]. }
  assert (Hcur : 0 <= staker_lookup staker st.(stakers)).
  { change 0 with Z.zero. apply staker_lookup_nonneg. exact Hforall. }
  unfold stake. simpl.
  apply andb_true_iff. split.
  - apply forallb_staker_update.
    + exact Hforall.
    + apply Z.leb_le. change Z.zero with 0. lia.
  - apply Z.leb_le. change Z.zero with 0. lia.
Qed.

(** [request_unstake] preserves I2.

    Requires that the pseudotokens to burn do not exceed the staker's balance
    ([pts ≤ staker_lookup staker st.(stakers)]) and do not exceed the total
    ([pts ≤ st.(total_pseudotokens)]).  These are enforced by the protocol's
    validation layer; the abstract model takes them as preconditions. *)
Theorem request_unstake_preserves_i2 :
  forall (st : pt_state) (staker : address) (tez : Z),
  check_i2 st = true ->
  pseudotokens_of_tez st tez <= staker_lookup staker st.(stakers) ->
  pseudotokens_of_tez st tez <= st.(total_pseudotokens) ->
  check_i2 (request_unstake st staker tez) = true.
Proof.
  intros st staker tez Hi2 Hpts_cur Hpts_total.
  unfold check_i2 in *.
  apply andb_true_iff in Hi2 as [Hforall Htotal].
  apply Z.leb_le in Htotal.
  change Z.zero with 0 in Htotal.
  set (pts := pseudotokens_of_tez st tez) in *.
  assert (Hcur : 0 <= staker_lookup staker st.(stakers)).
  { change 0 with Z.zero. apply staker_lookup_nonneg. exact Hforall. }
  unfold request_unstake. simpl.
  apply andb_true_iff. split.
  - apply forallb_staker_update.
    + exact Hforall.
    + apply Z.leb_le. change Z.zero with 0. lia.
  - apply Z.leb_le. change Z.zero with 0. lia.
Qed.

(** [apply_slash] preserves I2 trivially: it does not change [total_pseudotokens]
    or the [stakers] map. *)
Theorem apply_slash_preserves_i2 :
  forall (st : pt_state) (pct : Z),
  check_i2 st = true ->
  check_i2 (apply_slash st pct) = true.
Proof.
  intros st pct Hi2.
  unfold check_i2, apply_slash. simpl.
  exact Hi2.
Qed.

(* =========================================================================
   I3: staked_frozen non-negativity
   ========================================================================= *)

(** I3 — Staked-frozen non-negativity. *)
Definition check_i3 (st : pt_state) : bool :=
  Z.leb Z.zero st.(staked_frozen).

(** [tez_of_pseudotokens st pts ≤ staked_frozen] when [pts ≤ total_pseudotokens].
    Used to show [request_unstake] cannot make [staked_frozen] negative. *)
Lemma tez_of_pseudotokens_le_frozen :
  forall (st : pt_state) (pts : Z),
  0 <= pts ->
  pts <= st.(total_pseudotokens) ->
  0 <= st.(staked_frozen) ->
  tez_of_pseudotokens st pts <= st.(staked_frozen).
Proof.
  intros st pts Hpts Hpts_le Hfrozen.
  unfold tez_of_pseudotokens.
  destruct (Z.eqb st.(total_pseudotokens) Z.zero) eqn:Heq.
  - (* total_pseudotokens = 0: returns pts directly; pts ≤ 0 ≤ staked_frozen *)
    apply Z.eqb_eq in Heq. change Z.zero with 0 in Heq. lia.
  - (* total_pseudotokens > 0 *)
    assert (Htotal_pos : 0 < st.(total_pseudotokens)).
    { apply Z.eqb_neq in Heq. change Z.zero with 0 in Heq. lia. }
    assert (H1 : Z.mul pts st.(staked_frozen) <=
                 Z.mul st.(total_pseudotokens) st.(staked_frozen)).
    { apply Z.mul_le_mono_nonneg_r; lia. }
    assert (H2 : Z.div (Z.mul pts st.(staked_frozen)) st.(total_pseudotokens) <=
                 Z.div (Z.mul st.(total_pseudotokens) st.(staked_frozen))
                       st.(total_pseudotokens)).
    { apply Z.div_le_mono; lia. }
    assert (H3 : Z.div (Z.mul st.(total_pseudotokens) st.(staked_frozen))
                       st.(total_pseudotokens) = st.(staked_frozen)).
    { rewrite Z.mul_comm. apply Z.div_mul. lia. }
    lia.
Qed.

(** [slash_tez ≤ staked_frozen] when [pct ∈ [0, 10000]] and [staked_frozen ≥ 0].
    Used to show [apply_slash] cannot make [staked_frozen] negative. *)
Lemma slash_tez_le_frozen :
  forall (st : pt_state) (pct : Z),
  0 <= st.(staked_frozen) ->
  0 <= pct ->
  pct <= 10000 ->
  Z.div (Z.mul st.(staked_frozen) pct) 10000 <= st.(staked_frozen).
Proof.
  intros st pct Hfrozen Hpct_lo Hpct_hi.
  assert (H1 : Z.mul st.(staked_frozen) pct <=
               Z.mul st.(staked_frozen) 10000).
  { apply Z.mul_le_mono_nonneg_l; lia. }
  assert (H2 : Z.div (Z.mul st.(staked_frozen) pct) 10000 <=
               Z.div (Z.mul st.(staked_frozen) 10000) 10000).
  { apply Z.div_le_mono; lia. }
  assert (H3 : Z.div (Z.mul st.(staked_frozen) 10000) 10000 = st.(staked_frozen)).
  { apply Z.div_mul. lia. }
  lia.
Qed.

(* =========================================================================
   I3 preservation theorems
   ========================================================================= *)

(** I3 holds for the empty state. *)
Lemma empty_state_i3 : check_i3 empty_pt_state = true.
Proof.
  unfold check_i3, empty_pt_state. simpl. reflexivity.
Qed.

(** [stake] preserves I3: [staked_frozen] increases by [tez ≥ 0]. *)
Theorem stake_preserves_i3 :
  forall (st : pt_state) (staker : address) (tez : Z),
  check_i3 st = true ->
  0 <= tez ->
  check_i3 (stake st staker tez) = true.
Proof.
  intros st staker tez Hi3 Htez.
  unfold check_i3 in *.
  apply Z.leb_le in Hi3.
  change Z.zero with 0 in Hi3.
  unfold stake. simpl.
  apply Z.leb_le. change Z.zero with 0. lia.
Qed.

(** [request_unstake] preserves I3: the tez returned does not exceed
    [staked_frozen] when [pts ≤ total_pseudotokens].

    Preconditions (enforced by protocol validation layer):
    - [pts ≤ total_pseudotokens] (staker can't withdraw more than total supply)
    - [0 ≤ pts] (non-negative token count) *)
Theorem request_unstake_preserves_i3 :
  forall (st : pt_state) (staker : address) (tez : Z),
  check_i3 st = true ->
  pseudotokens_of_tez st tez <= st.(total_pseudotokens) ->
  0 <= pseudotokens_of_tez st tez ->
  check_i3 (request_unstake st staker tez) = true.
Proof.
  intros st staker tez Hi3 Hpts_total Hpts_nonneg.
  unfold check_i3 in *.
  apply Z.leb_le in Hi3.
  change Z.zero with 0 in Hi3.
  unfold request_unstake. simpl.
  apply Z.leb_le. change Z.zero with 0.
  assert (H : tez_of_pseudotokens st (pseudotokens_of_tez st tez) <=
              st.(staked_frozen)).
  { apply tez_of_pseudotokens_le_frozen;
    [exact Hpts_nonneg | exact Hpts_total | exact Hi3]. }
  lia.
Qed.

(** [apply_slash] preserves I3: the slash amount does not exceed [staked_frozen]
    when [pct ∈ [0, 10000]]. *)
Theorem apply_slash_preserves_i3 :
  forall (st : pt_state) (pct : Z),
  check_i3 st = true ->
  0 <= pct ->
  pct <= 10000 ->
  check_i3 (apply_slash st pct) = true.
Proof.
  intros st pct Hi3 Hpct_lo Hpct_hi.
  unfold check_i3 in *.
  apply Z.leb_le in Hi3.
  change Z.zero with 0 in Hi3.
  unfold apply_slash. simpl.
  apply Z.leb_le. change Z.zero with 0.
  assert (H : Z.div (Z.mul st.(staked_frozen) pct) 10000 <= st.(staked_frozen)).
  { apply slash_tez_le_frozen; lia. }
  lia.
Qed.

(* =========================================================================
   I18: pseudotoken conversion rate defined
   ========================================================================= *)

(** I18 — [staked_frozen = 0 → total_pseudotokens = 0].
    Ensures the pseudotoken conversion rate is always well-defined.

    Note: this invariant is VIOLATED by [apply_slash] when [pct = 10000]
    (Finding 22 in the divergence audit): slashing reduces [staked_frozen] to 0
    without burning pseudotokens. *)
Definition check_i18 (st : pt_state) : bool :=
  if Z.eqb st.(staked_frozen) 0 then Z.eqb st.(total_pseudotokens) 0 else true.

(** I18 holds for the empty state. *)
Lemma empty_state_i18 : check_i18 empty_pt_state = true.
Proof.
  unfold check_i18, empty_pt_state. reflexivity.
Qed.

(** [stake] preserves I18.
    After staking, [new_staked_frozen = staked_frozen + tez ≥ 0].  The only
    way [new_staked_frozen = 0] is if both components are 0; then I18 gives
    [total_pts = 0] and minting 0 tez yields 0 pseudotokens. *)
Theorem stake_preserves_i18 :
  forall (st : pt_state) (staker : address) (tez : Z),
  check_i18 st = true ->
  0 <= st.(staked_frozen) ->
  0 <= tez ->
  check_i18 (stake st staker tez) = true.
Proof.
  intros st staker tez Hi18 Hfrozen Htez.
  unfold check_i18, stake. simpl.
  destruct (Z.eqb (st.(staked_frozen) + tez) 0) eqn:Hnew.
  - apply Z.eqb_eq in Hnew.
    assert (Hsf  : st.(staked_frozen) = 0) by lia.
    assert (Ht0  : tez = 0) by lia. subst tez.
    unfold check_i18 in Hi18.
    rewrite Hsf, Z.eqb_refl in Hi18. simpl in Hi18.
    apply Z.eqb_eq in Hi18.
    (* Hi18 : total_pts = 0 *)
    rewrite Hi18. unfold pseudotokens_of_tez. rewrite Hi18. reflexivity.
  - reflexivity.
Qed.

(** [request_unstake] preserves I18.
    If [new_staked_frozen = 0], we show [new_total_pts = 0] by case analysis:
    (a) [total_pts = 0]: precondition forces [pts = 0], done.
    (b) [total_pts > 0] and [staked_frozen = 0]: I18 contradicts [total_pts > 0].
    (c) [total_pts > 0] and [staked_frozen > 0]: Euclidean division shows
        [tez_of_pseudotokens = staked_frozen] forces [pts = total_pts].

    Preconditions match [request_unstake_preserves_i3]:
    [pts ≥ 0] and [pts ≤ total_pseudotokens]. *)
Theorem request_unstake_preserves_i18 :
  forall (st : pt_state) (staker : address) (tez : Z),
  check_i18 st = true ->
  0 <= st.(staked_frozen) ->
  0 <= st.(total_pseudotokens) ->
  0 <= pseudotokens_of_tez st tez ->
  pseudotokens_of_tez st tez <= st.(total_pseudotokens) ->
  check_i18 (request_unstake st staker tez) = true.
Proof.
  intros st staker tez Hi18 Hfrozen Htotal Hpts_nn Hpts_le.
  unfold check_i18, request_unstake. simpl.
  destruct (Z.eqb (st.(staked_frozen) -
              tez_of_pseudotokens st (pseudotokens_of_tez st tez)) 0) eqn:Hnew.
  - apply Z.eqb_eq in Hnew.
    set (pts := pseudotokens_of_tez st tez) in *.
    assert (Hact : tez_of_pseudotokens st pts = st.(staked_frozen)) by lia.
    apply Z.eqb_eq.
    destruct (Z.eq_dec st.(total_pseudotokens) 0) as [Htotal0 | Htotal_ne].
    + (* total_pts = 0 → pts ≤ 0 and pts ≥ 0 → pts = 0 *)
      lia.
    + assert (Htp : 0 < st.(total_pseudotokens)) by lia.
      destruct (Z.eq_dec st.(staked_frozen) 0) as [Hfz | Hfne].
      * (* staked_frozen = 0: I18 → total_pts = 0, contradicts Htp *)
        unfold check_i18 in Hi18.
        rewrite Hfz, Z.eqb_refl in Hi18. simpl in Hi18.
        apply Z.eqb_eq in Hi18. lia.
      * (* staked_frozen > 0, total_pts > 0: Euclidean division argument *)
        assert (Hfp : 0 < st.(staked_frozen)) by lia.
        unfold tez_of_pseudotokens in Hact.
        change Z.zero with 0 in Hact.
        assert (Htne : Z.eqb st.(total_pseudotokens) 0 = false)
          by (apply Z.eqb_neq; lia).
        rewrite Htne in Hact. simpl in Hact.
        (* Hact : Z.div (pts * staked_frozen) total_pts = staked_frozen *)
        pose proof (Z.div_mod (Z.mul pts st.(staked_frozen))
                               st.(total_pseudotokens) ltac:(lia)) as Hmod.
        rewrite Hact in Hmod.
        assert (Hr : 0 <= (Z.mul pts st.(staked_frozen)) mod
                          st.(total_pseudotokens))
          by (apply Z.mod_pos_bound; lia).
        nia.
  - reflexivity.
Qed.

(* =========================================================================
   Phase A — New safety theorems
   ========================================================================= *)

(** A1 — Round-trip rounding loss: converting tez → pseudotokens → tez
    never inflates.  [tez_of_pseudotokens(pseudotokens_of_tez(st, t)) ≤ t].

    Proof: let [pts = ⌊t × T / S⌋].  From [Z.div_mod]:
    [S × pts ≤ t × T].  Then [T × ⌊pts × S / T⌋ ≤ pts × S ≤ t × T],
    so [⌊pts × S / T⌋ ≤ t].  All steps by [nia] from the Euclidean
    remainder bounds. *)
Theorem round_trip_le :
  forall (st : pt_state) (tez : Z),
  0 <= tez ->
  0 < st.(total_pseudotokens) ->
  0 < st.(staked_frozen) ->
  tez_of_pseudotokens st (pseudotokens_of_tez st tez) <= tez.
Proof.
  intros st tez Htez Htotal Hfrozen.
  unfold tez_of_pseudotokens, pseudotokens_of_tez.
  (* Dispatch on eqb: total_pseudotokens ≠ 0 so the false branch applies *)
  destruct (Z.eqb st.(total_pseudotokens) Z.zero) eqn:Htne.
  - (* total_pseudotokens = 0 contradicts Htotal *)
    apply Z.eqb_eq in Htne. change Z.zero with 0 in Htne. lia.
  - simpl.
    set (T := st.(total_pseudotokens)).
    set (S := st.(staked_frozen)).
    (* Euclidean decomposition of tez × T by S *)
    pose proof (Z.div_mod (Z.mul tez T) S ltac:(lia)) as Hmod1.
    pose proof (Z.mod_pos_bound (Z.mul tez T) S ltac:(lia)) as Hbound1.
    set (pts := Z.div (Z.mul tez T) S).
    (* Euclidean decomposition of pts × S by T — posed BEFORE set result
       so that the subsequent set replaces the division term in Hmod2 *)
    pose proof (Z.div_mod (Z.mul pts S) T ltac:(lia)) as Hmod2.
    pose proof (Z.mod_pos_bound (Z.mul pts S) T ltac:(lia)) as Hbound2.
    set (result := Z.div (Z.mul pts S) T).
    (* From Hmod1: S × pts + r1 = tez × T  (r1 ≥ 0)
       From Hmod2: T × result + r2 = pts × S  (r2 ≥ 0)
       So T × result = tez × T - r1 - r2 ≤ tez × T → result ≤ tez. *)
    nia.
Qed.

(** A2 — [apply_slash] cannot preserve I18: Finding 22 as a machine-checked
    counter-example theorem.  A 100% slash ([pct = 10000]) on a state with
    [total_pseudotokens = 1] and [staked_frozen = 1] drives [staked_frozen]
    to 0 while leaving [total_pseudotokens = 1]. *)
Theorem apply_slash_violates_i18 :
  exists (st : pt_state) (pct : Z),
  check_i18 st = true /\
  check_i18 (apply_slash st pct) = false.
Proof.
  exists {| total_pseudotokens := 1; staked_frozen := 1; stakers := nil |}.
  exists 10000.
  split; reflexivity.
Qed.

(** A3 — [apply_slash] leaves [total_pseudotokens] unchanged.
    Slashing reduces [staked_frozen] only; the pseudotoken count is
    invariant.  This is the L4 (decay-only) property at the operation level. *)
Theorem apply_slash_total_pt_unchanged :
  forall (st : pt_state) (pct : Z),
  (apply_slash st pct).(total_pseudotokens) = st.(total_pseudotokens).
Proof.
  intros st pct. unfold apply_slash. simpl. reflexivity.
Qed.
