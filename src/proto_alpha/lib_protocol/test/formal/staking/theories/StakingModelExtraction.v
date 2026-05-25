(** StakingModelExtraction — Extract ConsensusStakingSpec transitions to OCaml.

    Zarith-based extraction (2026-04-21).  Earlier versions mapped Rocq's
    [Z] to OCaml's [int] (63-bit), which silently overflowed inside
    [apply_one_pending] when [a_tot * self_stake] exceeded 2^62.  The
    differential-mode PBT (see [test/staking_differential.ml]) caught this when
    [self_stake] reached ~15B mutez.  Switching to [ExtrOcamlZBigInt]
    extracts [Z], [positive], [N] to [Big_int_Z.big_int] (Zarith), giving
    arbitrary precision and eliminating the overflow class entirely.

    After [Section ConsensusStaking] closes, each transition acquires the
    section variables it references as leading [Z.t] arguments.  Stage A+C
    (2026-04-30) lifted [stk_cycle] to a network-level parameter; Stage B
    (2026-05-01) further lifted the cycle-indexed snap field
    [stk_active_stake_snap] to a network-level [net_selection] field, and
    [do_reward]/[apply_reward]/[do_reward_split] now take a resolved
    [snap : Z*Z = (frozen, weighted_delegated)] directly rather than
    looking it up from a per-baker cmap:

      do_stake             K del cal delta sigma
      do_request_unstake   del cal tau cycle sigma
      do_reward            G K E snap rho sigma
      tick_baker_cycle_end  RightsDelay TolerableInactivity G W K E
                                snap cycle rho sigma
      do_denounce          R P p_db N m mb cycle sigma
      do_finalize          D R Sp staker c cycle sigma
      do_change_delegate   caller cycle sigma
      do_reactivate        cycle sigma
      do_set_delegate      del cal sigma
      apply_one_pending    G K sigma mp
      do_slash_pct         P p_db N mb

    Network-level (Stage A+C + Stage B):
      net_lookup  / net_update      operate on [bakers n]
      net_sel_lookup / net_sel_set  operate on [net_selection n]
      do_reward_net                 looks up snap from [net_selection] then
                                    calls per-baker [do_reward]
      do_global_tick                replaces per-baker [do_tick_cycle_net];
                                    fans [tick_baker_cycle_end] across all
                                    bakers while atomically refreshing
                                    [net_selection] for each baker; bumps
                                    [current_cycle] by 1.
*)

From Stdlib Require Import ZArith List Bool Extraction.
From Stdlib Require Import ExtrOcamlBasic ExtrOcamlZBigInt.
From Stdlib Require Import QArith Qminmax.
Require Import StakingSpec.StakingTypes.
Require Import StakingSpec.Shares.
Require Import StakingSpec.ConsensusStakingSpec.
Require Import StakingSpec.NetworkStakingSpec.
Require Import StakingSpec.RewardFormula.
Require Import StakingSpec.AdaptiveIssuance.
Require Import StakingSpec.BakingRights.

(* -------------------------------------------------------------------------
   nat — fuel counter in [slash_buckets_n]; keep as OCaml int for efficiency.
   ------------------------------------------------------------------------- *)

Extract Inductive nat => "int" ["0" "(fun x -> x + 1)"]
  "(fun fz fs n -> if n = 0 then fz () else fs (n - 1))".
Extract Inlined Constant Nat.add  => "(+)".
Extract Inlined Constant Z.to_nat =>
  "(fun z -> if Big_int_Z.sign_big_int z <= 0 then 0
             else Big_int_Z.int_of_big_int z)".

(* -------------------------------------------------------------------------
   Booleans and list combinators — inline to native OCaml for performance.
   ([ExtrOcamlZBigInt] already handles Z/N/positive arithmetic.)
   ------------------------------------------------------------------------- *)

Extract Inlined Constant negb => "not".
Extract Inlined Constant andb => "(&&)".
Extract Inlined Constant orb  => "(||)".

Extract Inlined Constant List.filter    => "List.filter".
Extract Inlined Constant List.fold_left =>
  "(fun f l a -> List.fold_left f a l)".
Extract Inlined Constant List.fold_right =>
  "(fun f init l -> List.fold_right f l init)".

(* -------------------------------------------------------------------------
   QArith — map Rocq's [Q] to Zarith's [Q.t] (Phase 6.6.3.c+iii fix).

   QArith's [Q] is the record [{ Qnum : Z; Qden : positive }] with sole
   constructor [Qmake].  Under [ExtrOcamlZBigInt] both [Z] and [positive]
   already extract to [Big_int_Z.big_int] (= Zarith's [Z.t]); Zarith's
   [Q.make : Z.t -> Z.t -> Q.t] accepts that pair and normalises.  The
   destructor projects num/den; both [Q.num q] and [Q.den q] return
   Zarith [Z.t] which equals [big_int].

   The previous hand-written [extraction/AdaptiveIssuance.ml] is now
   replaced by the auto-extracted [AdaptiveIssuanceZ.ml], wrapped by a
   thin int-facing facade [extraction/AdaptiveIssuance.ml] (mirrors
   the StakingModelZ → StakingModel facade pattern).
   ------------------------------------------------------------------------- *)

(* Rocq extracts records with N≥2 fields as N-tuples by default, so
   the [Qmake] constructor arrives as [Qmake (n, d)] (single tuple arg)
   not curried.  Realizer must pattern-match the tuple. *)
Extract Inductive Q => "Q.t" ["(fun (n, d) -> Q.make n d)"]
  "(fun f q -> f (Q.num q, Q.den q))".

Extract Inlined Constant Qmin => "Q.min".
Extract Inlined Constant Qmax => "Q.max".
Extract Inlined Constant Qmult => "Q.mul".
Extract Inlined Constant Qplus => "Q.add".
Extract Inlined Constant Qminus => "Q.sub".
Extract Inlined Constant Qdiv => "Q.div".
Extract Inlined Constant Qinv => "Q.inv".
Extract Inlined Constant Qopp => "Q.neg".
Extract Inlined Constant Qle_bool => "Q.leq".
Extract Inlined Constant Qeq_bool => "Q.equal".
(* [inject_Z n = n/1].  Use Zarith's [Q.of_bigint] which avoids referencing
   [Z.one] (the extracted file defines its own [module Z], shadowing Zarith). *)
Extract Inlined Constant inject_Z => "Q.of_bigint".

(* -------------------------------------------------------------------------
   Extraction targets
   ------------------------------------------------------------------------- *)

Set Extraction Output Directory "extraction".

Extraction Language OCaml.
Extraction "StakingModelZ"
  initial_staking_state
  initial_network_state
  do_slash_pct
  do_stake
  do_request_unstake
  do_reward
  tick_baker_cycle_end
  do_denounce
  do_reactivate
  do_finalize
  do_change_delegate
  do_set_delegate
  apply_one_pending
  (* Multi-baker wrapper (Phase 5, session 33) — see NetworkStakingSpec.v.
     Stage A+C (2026-04-30): [do_tick_cycle_net] replaced by [do_global_tick];
     [bakers] / [current_cycle] projectors expose the new record fields. *)
  bakers
  current_cycle
  net_lookup
  net_update
  (* Stage B (2026-05-01): network-level selection helpers and field
     accessor for the lifted snap. *)
  net_selection
  net_sel_lookup
  net_sel_set
  cmap_pair_get
  cmap_pair_set
  do_stake_net
  do_request_unstake_net
  do_reward_net
  do_global_tick
  do_denounce_net
  do_finalize_net
  do_change_delegate_net
  do_set_delegate_net
  do_reactivate_net
  (* F-42 closure (lens-1 second-pass top-5, 2026-05-08) *)
  do_attesting_reward_net
  (* F-22 + F-23 closure (lens-1 top-5, 2026-05-08) *)
  do_register_consensus_update_net
  historical_consensus_pkh
  consensus_lookup_entries
  consensus_update_entries
  consensus_at_or_before
  (* F-11 closure (lens-1 top-5, 2026-05-08) *)
  do_denounce_batch_net
  sum_rights_entries
  (* Phase 6.6.1 reward formula (session 33g) *)
  sum_weights
  tez_from_weights
  per_block_proposer_reward
  per_block_baker_reward
  (* Phase 6.6.4+iii (2026-04-27): baking-rights spec extraction.
     Sharing the same [Extraction] block as [StakingModelZ] avoids the
     [staking_state] type-clash that a separate [Extraction
     "BakingRightsZ"] block would create.  Closes the trust gap on
     the hand-written [extraction/BakingRights.ml] (same pattern as
     [AdaptiveIssuance]). *)
  baker_total_frozen
  has_minimal_frozen_stake_b
  has_minimal_stake_to_participate_b
  eligible_baker
  stake_distribution
  cumulative_cdf
  baking_rights_sample.

(* -------------------------------------------------------------------------
   Adaptive issuance extraction — Phase 6.6.3.c+iii (2026-04-27).

   Replaces hand-written [extraction/AdaptiveIssuance.ml] with the
   auto-extracted [AdaptiveIssuanceZ.ml].  Closes the trust-root expansion
   flagged in the policy audit: the OCaml-side AI computation is now
   produced by [Rocq Extraction] from [theories/AdaptiveIssuance.v], not
   transcribed by hand.
   ------------------------------------------------------------------------- *)

Extraction "AdaptiveIssuanceZ"
  truncate_reward_coeff
  compute_extremum
  compute_min
  compute_max
  dyn_max
  compute_reward_coeff_ratio_without_bonus
  ai_coefficient_static
  compute_coeff
  ai_coefficient_full
  (* F-48 closure (lens-1 second-pass top-5, 2026-05-08) *)
  compute_bonus.
